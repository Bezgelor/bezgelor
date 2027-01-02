defmodule BezgelorWorld.Zone.PortalPads do
  @moduledoc """
  Instance portals a player walks into: the zone's side of the portals the client offers no
  click for.

  The client gives a unit the "InstancePortal" activation (entry 0x24 of its activation table
  at 0x140c48150, cursor "Instance", range 6) only when the unit's Creature2
  `instancePortalId` names an InstancePortal.tbl row of `instancePortalTypeEnum` 1 or 3
  (WildStar64.exe 1.7.8.16042, 0x140479d06: `FUN_1402092a0`, the InstancePortal table, then
  `type - 1 & ~2 == 0`). A portal of type 0 (an entrance: Stormtalon's Lair In 23700, the
  Ruins of Kel Voreth, the four Combat Training Room teleporters 71103, 71122, 71123, 71124)
  or 2 (an exit: Stormtalon's Lair Out 23701) has none, so right-click and F send nothing, and
  neither does a portal object with no row (the Combat Training Room's way out, 70970). Those
  are used by stepping into them, as the Eldan Teleporters are (`BezgelorWorld.Teleporters`):
  the server sees the player arrive on the portal and takes it through
  (`BezgelorWorld.Instances.portal_interact/2`, sent to the player's connection as
  `{:use_portal, unit_id}`): in, out, or the game mode dialog.

  ## The rule

  A walk-in portal (`walk_in?/1`) is an InstancePortal object (Creature2 CreationTypeEnum 14)
  with no activate spell and no clickable portal row, whose destination the server knows
  (`Instances.portal/1`; the entrance of an instance the server does not have counts, and tells the
  player so), or any other object with no activate spell that the instance data lists
  as an entrance or exit (`open_world_portal`, `housing_portal`, `exit_portal`): a teleporter pad
  of a quest map such as the "Q6734 Outside Teleporter" (59571, a Simple object) into the tower of Research Station
  Tideborn (world 2161, #996). An exit is a pad only inside an instanced map (`index/1`): one
  captured in the open world leads nowhere from there. It fires when the player steps within
  `radius_of/1` of it (half its unit's hit radius, the centre of the pad), or into one of its
  further triggers (`triggers_of/1`), under the
  Eldan Teleporters' rule (`Teleporters.step/4`): never for a player first seen inside it
  (arrival, login), armed again once the player has left it by the re-arm margin. A portal the
  player does not see (a quest-state gate, `Zone.VisibilityGates`: the Dominion Tanking
  teleporter 71103 shows only with 10037 or 10069 accepted) never fires, and one that appears
  under the player waits until it steps off and on again.

  ## Doors without a press

  A door of `objective_teleports.json` that anyone may use (`quest` null) is walked into as well when
  the client offers no press for its unit (`walk_in_door?/1`). For a unit with no activate spell the
  client offers "Interact" only when `prerequisiteIdAnimState` names a prerequisite that holds, or a
  quest objective asks for the unit (0x140479560): the Prosperity Caverns 'Tunnel' (45987, 1050) has one,
  the Necrohive Entrance (26655, "Top Tier Taste") and the other Explorer doors with no activate spell
  have none, so a player saw a door and no way to use it (reports 1732, 1967, 2491, 2640).
  (An Explorer gets the path's own ExplorerDoor click, 0x140722830. An entry with `"pressed": true` is used
  by that click alone, as a retail recording shows of the two panels of "Dark Mysteries", 26475 and 26476.) The
  trigger is the Eldan Teleporters' (`Teleporters.radius/0`). A press, should a client send one, still
  works (`Zone.Instance.plain_exit_unit/4`).

  The same holds for an exit unit of one quest that no step of the quest names as its unit
  (`walk_in_quest_door?/1`): the Harmonious Portal (59643) of "Occasionally, Power Uncorrupts" (9068),
  whose step "Enter the Harmonious Portal" is a place and is credited on the way to it. It takes only a
  player who holds the quest (accepted, or achieved and not handed in), and nobody while their client can
  still be showing a loading screen (`Zone.Arrival`).

  ## Lit and dim

  A pad whose look depends on the player's quests is used only while the client shows it lit.
  Creature2 gives a unit up to five animation priorities, `modelSequenceIdAnimationPriority00`
  to `04`, each under `prerequisiteIdPriority00` to `04` (0: none); the client copies both lists
  from the Creature2 row into the unit's creation data (WildStar64.exe 1.7.8.16042,
  0x140485490: +0x274 and +0x288 of the row, five entries each) and the unit plays the first
  sequence whose prerequisite holds (the reading `Scripts.CallOfTheGuardian` and
  `Zone.PlayerQuests.checklist_shown?/3` rest on: the Flingatron's wreck, the Signal Flare's
  light). The four Combat Training Room teleporters play AP_State0_Idle (ModelSequence 1118)
  under their quests' prerequisite and AP_State2_Idle (1122) otherwise: Exile Healing 71123
  under 38064 (10043 or 10072 accepted), Exile Tanking 71124 under 38063 (10070 or 10071),
  Dominion Healing 71122 under 38062 (10073 or 10074), Dominion Tanking 71103 under 38061
  (10037 or 10069). So the lit pad is the one of the player's quest, as the owner saw
  (2026-10-22: with 10043 turned in, the dim Tanking pad still took an Exile Medic in).

  The rule (`lit_rule/1`, `lit?/2`): a pad with a conditional animation priority is lit when the
  first priority whose prerequisite holds is a conditional one, and fires only then. Derived:
  it reads the client's own condition from the client's own data, for every walk-in pad that
  has one. Applied only when every such prerequisite is one the server reads from the quest log
  alone (`Zone.VisibilityGates.quest_gate?/1`); another pad keeps firing as before.

  A door without a press follows the same rule: the Exit Teleporter of the Recombination Chamber (33884,
  "Blinding Light" 6882) plays AP_State1_Idle (1120) under 12104, the quest's objective 2 done (the panel
  beside it used), and AP_State0_Idle (1118) otherwise.

  Designed (docs/design/designed-values.md, "Instanced maps"): the fraction of the hit radius,
  and that a portal of these types is used by walking into it. Logs `[Portal]`; telemetry
  `[:bezgelor, :portal_pad, :use]` with `creature_id` and `world_id`.
  """

  require Logger

  alias BezgelorData.Store
  alias BezgelorWorld.{Instances, Interaction, ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Arrival, Creatures, VisibilityGates}

  @instance_portal 14
  # InstancePortal.tbl instancePortalTypeEnum the client offers a click for (0x140479d06).
  @clickable [1, 3]
  # The trigger is the pad's centre: half its unit's hit radius (`BezgelorWorld.Spell.Unit.hit_radius/1`).
  # No trigger volume is in the client data (the master plan: "Trigger volumes and navmesh files
  # (neither exists in the client)"), so the hit radius is the only size the data gives.
  @radius_fraction 0.5

  @type pad :: %{
          id: non_neg_integer(),
          guid: non_neg_integer(),
          creature_id: non_neg_integer(),
          position: {float(), float(), float()},
          radius: float(),
          lit: lit_rule()
        }

  @typedoc "A unit's animation priorities, `[{model_sequence_id, prerequisite_id}]` in order, or nil (no conditional look)."
  @type lit_rule :: [{non_neg_integer(), non_neg_integer()}] | nil

  @doc """
  The trigger radius of walk-in portal `creature_id`: its fraction (`@radius_fraction`, 0.5) of
  its unit's hit radius. The client gives no trigger volume, so the centre of the pad is the
  part of the unit's own size the data gives. A portal whose entry in transport_ships.json names a
  `trigger_radius` takes that instead: a portal drawn wider than its unit's hit radius (Morek
  Throg's Lair In and Out, 14032 and 17855: retest F1 round 2, walked through and not used); so does
  an instance portal whose entrance in the instance data names one (Stormtalon's Lair In, 23700, the
  same portal model). A `wide_trigger_radius` is taken before both: Morek Throg's Lair Out (17855), report 1809,
  walked through 2.6-3.6 m from its centre, and In (14032), report 2690, used from 2.8 m.
  """
  @spec radius_of(non_neg_integer()) :: float()
  def radius_of(creature_id),
    do:
      if(walk_in_door?(creature_id) or walk_in_quest_door?(creature_id),
        do: Teleporters.radius(),
        else: portal_radius(creature_id)
      )

  defp portal_radius(creature_id) do
    entry =
      BezgelorWorld.TransportShips.walk_in(creature_id) ||
        BezgelorData.Instances.portals()[creature_id]

    case entry do
      %{wide_trigger_radius: radius} -> radius
      %{trigger_radius: radius} -> radius
      _ -> @radius_fraction * Unit.hit_radius(creature_id)
    end
  end

  @doc """
  The further triggers of walk-in portal `creature_id`, `[%{position, radius}]`: places away from its
  unit's centre where players stand to walk into it, from its entrance in the instance data or its entry in
  transport_ships.json (`triggers`). Stormtalon's Lair In (23700, reports 418 and 837): its unit stands 7.6 m above and 6 m
  to one side of the ground where the players who tried to walk in stood.
  The Ruins of Kel Voreth (33528) and the Sanctuary of the Swordmaiden (52411): the unit is the middle
  of a portal 33 m in radius, 17 and 19 m above its floor; the triggers cover the floor behind it.
  Morek Throg's Lair Out (17855, GitHub #953): the floor under the lair's other portal, which players meet first.
  """
  @spec triggers_of(non_neg_integer()) :: [
          %{position: {float(), float(), float()}, radius: float()}
        ]
  def triggers_of(creature_id) do
    case BezgelorWorld.TransportShips.walk_in(creature_id) ||
           BezgelorData.Instances.portals()[creature_id] do
      %{triggers: triggers} -> triggers
      _ -> []
    end
  end

  @doc """
  Is Creature2 `creature_id` an instance portal a player uses by walking into it: an
  InstancePortal object, or an object the instance data lists as an entrance or exit, with no
  activate spell, whose portal row (if any) is not one the client offers a click for, and whose
  destination the server knows, or the entrance of an instance it does not have (`direction: :unbuilt`).
  """
  @spec walk_in?(non_neg_integer()) :: boolean()
  def walk_in?(creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         true <-
           Map.get(creature, :CreationTypeEnum) == @instance_portal or
             Map.has_key?(BezgelorData.Instances.portals(), creature_id),
         true <- no_activate_spell?(creature),
         false <- clickable?(Map.get(creature, :instancePortalId) || 0),
         {:ok, _portal} <- Instances.portal(creature_id) do
      true
    else
      _ -> false
    end
  end

  @doc """
  Is Creature2 `creature_id` a door a player uses by walking into it: no portal, an exit unit of
  `objective_teleports.json` for anyone that is not `pressed`, with no activate spell and no `prerequisiteIdAnimState`, so
  that the client offers no press for it (see "Doors without a press").
  """
  @spec walk_in_door?(non_neg_integer()) :: boolean()
  def walk_in_door?(creature_id) do
    case ObjectiveTeleports.exit_unit(creature_id, nil) do
      %{quest: nil, pressed: false} -> no_press?(creature_id)
      _ -> false
    end
  end

  @doc """
  Is Creature2 `creature_id` a quest's door a player uses by walking into it: an exit unit of
  `objective_teleports.json` for a quest, with no press as in `walk_in_door?/1`, that no objective of the
  quest names as its unit (a step that does would make the client offer the press)?
  """
  @spec walk_in_quest_door?(non_neg_integer()) :: boolean()
  def walk_in_quest_door?(creature_id) do
    case ObjectiveTeleports.exit_quests(creature_id) do
      [] -> false
      quests -> no_press?(creature_id) and not Enum.any?(quests, &asks_for?(&1, creature_id))
    end
  end

  defp no_press?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        (Map.get(creature, :prerequisiteIdAnimState) || 0) == 0 and
          (Map.get(creature, :instancePortalId) || 0) == 0 and no_activate_spell?(creature)

      _ ->
        false
    end
  end

  defp asks_for?(quest_id, creature_id) do
    case Info.get(quest_id) do
      {:ok, info} ->
        Enum.any?(info.objectives, fn o ->
          o.data == creature_id or
            creature_id in BezgelorData.Paths.target_group_creatures(o.target_group || 0)
        end)

      _ ->
        false
    end
  end

  # The doors without a press among a zone's creatures (`walk_in_door?/1`, `walk_in_quest_door?/1`), each
  # with its look rule.
  defp doors(creatures) do
    for id <- creatures |> Creatures.list() |> Enum.map(& &1.entity.creature_id) |> Enum.uniq(),
        walk_in_door?(id) or walk_in_quest_door?(id),
        into: %{},
        do: {id, lit_rule(id)}
  end

  # Prerequisite type QuestObjective (`Spell.Prerequisite`): objective `value` of quest `objectId` is done.
  @quest_objective 68
  @equal 1

  @doc """
  Does using a unit of Creature2 `creature_id` light one of `pads`: is the step the unit serves (its
  `questAnimStateId`, a quest, and `questAnimObjectiveIndex`) the one a pad's look asks for? The Exit
  Teleporter Panel (33443) of "Blinding Light" (6882, objective 2) and the Exit Teleporter (33884). Such a
  switch stays where it is once used: the pad is what the player goes on to.
  """
  @spec switch?([pad()], non_neg_integer()) :: boolean()
  def switch?(pads, creature_id) do
    with [_ | _] = rules <- for(%{lit: [_ | _] = rule} <- pads, do: rule),
         {:ok, unit} <- Store.get_creature_full(creature_id),
         quest when is_integer(quest) and quest > 0 <- Map.get(unit, :questAnimStateId) do
      step = {quest, Map.get(unit, :questAnimObjectiveIndex) || 0}

      Enum.any?(rules, fn rule ->
        Enum.any?(rule, fn {_sequence, p} -> asked_step(p) == step end)
      end)
    else
      _ -> false
    end
  end

  # The quest step a prerequisite asks to be done, `{quest, objective index}`, or nil.
  defp asked_step(prerequisite) do
    case Store.get_prerequisite(prerequisite) do
      {:ok, %{prerequisiteTypeId0: @quest_objective, prerequisiteComparisonId0: @equal} = row} ->
        {row.objectId0, row.value0}

      _ ->
        nil
    end
  end

  defp no_activate_spell?(creature),
    do:
      Enum.all?(0..3, &((Map.get(creature, String.to_atom("spell4IdActivate0#{&1}")) || 0) == 0))

  @doc """
  Does the client offer a click for Creature2 `creature_id`: its InstancePortal row is of type
  1 or 3 (see the moduledoc), or it is a quest object with an activate spell that the instance
  data names as a door (`quest_door?/1`), or a housing Biome plug's portal
  (`BezgelorWorld.TransportShips.biome_portal/1`: the Everstar Grove one is a Simple object with an activate
  spell and no portal row). Such a unit is used by clicking it, not by walking into it.
  """
  @spec clickable_portal?(non_neg_integer()) :: boolean()
  def clickable_portal?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        clickable?(Map.get(creature, :instancePortalId) || 0) or
          quest_door?(creature_id, creature) or
          BezgelorWorld.TransportShips.biome_portal(creature_id) != nil

      _ ->
        false
    end
  end

  # A quest object that is a door into or out of an instanced map: an object with an activate
  # spell (the instant 1817 of "The Dust Stalker's Access Panel", 16670) and no InstancePortal
  # row, which the instance data lists as an entrance (`open_world_portal`) or exit
  # (`exit_portal`). The press of the activate spell is the click; the spell succeeding takes the
  # player through (`activated/6`), as it does for a portal with a row. Designed
  # (docs/design/designed-values.md, "Instanced maps"): the client's data has no link from such an
  # object to its map, the quest text and markers are the evidence.
  defp quest_door?(creature_id, creature) do
    (Map.get(creature, :instancePortalId) || 0) == 0 and
      Map.get(creature, :CreationTypeEnum) != @instance_portal and
      not no_activate_spell?(creature) and
      Map.has_key?(BezgelorData.Instances.portals(), creature_id)
  end

  defp clickable?(0), do: false

  defp clickable?(portal_id) do
    case Store.get_instance_portal(portal_id) do
      {:ok, %{instancePortalTypeEnum: type}} -> type in @clickable
      _ -> false
    end
  end

  @doc """
  Player `guid` activated unit `unit_id` (Creature2 `creature_id`, at `unit_position`; the
  player at `player_position`) by a click: with the unit's activate spell (ClientActivateUnitCast,
  from the spell's Activate effect) or without one (ClientActivateUnit). A portal the client
  offers a click for (`clickable_portal?/1`) that is within reach takes the player through,
  the way a ClientEntityInteract 0x24 on it does: the player's connection is sent
  `{:use_portal, unit_id}` and runs `BezgelorWorld.Instances.portal_interact/2`, which makes the
  reach, level and dialog checks again. Out of reach, nothing happens, as for any other unit.
  Any other unit: `state` unchanged.
  """
  @spec activated(
          map(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          tuple(),
          tuple()
        ) ::
          map()
  def activated(state, guid, unit_id, creature_id, unit_position, player_position) do
    with true <- clickable_portal?(creature_id),
         true <- Interaction.within_reach?(player_position, unit_position),
         %{connection: connection} = info when is_pid(connection) <- state.player_info[guid],
         # A portal row with an exit unit of objective_teleports.json moves the player through the exit
         # unit, not "instance not found".
         nil <- ObjectiveTeleports.exit_unit(creature_id, info[:quests]) do
      name = Map.get(Map.get(info, :character) || %{}, :name) || guid

      Logger.info(
        "[Portal] #{name} uses portal #{creature_id} (unit #{unit_id}) in world #{state.zone_id}"
      )

      send(connection, {:use_portal, unit_id})
      state
    else
      _ -> state
    end
  end

  @doc "The walk-in portals and doors among a zone's creatures."
  @spec index(Creatures.t() | term()) :: [pad()]
  def index(%Creatures{} = creatures) do
    walk_in =
      creatures
      |> Creatures.list()
      |> Enum.map(& &1.entity.creature_id)
      |> Enum.uniq()
      |> Enum.filter(&(walk_in?(&1) and leads_out?(&1, creatures.world_id)))
      |> Map.new(&{&1, lit_rule(&1)})

    walk_in = Map.merge(walk_in, doors(creatures))

    # A portal with further triggers (`triggers_of/1`) is a pad at each; they share the unit's id, so
    # using one disarms all of them.
    for creature <- Creatures.list(creatures),
        Map.has_key?(walk_in, creature.entity.creature_id),
        pad = %{
          id: creature.entity.guid,
          guid: creature.entity.guid,
          creature_id: creature.entity.creature_id,
          position: Map.get(creature, :spawn_position) || creature.entity.position,
          radius: radius_of(creature.entity.creature_id),
          lit: walk_in[creature.entity.creature_id]
        },
        trigger <- [nil | triggers_of(creature.entity.creature_id)] do
      if trigger, do: %{pad | position: trigger.position, radius: trigger.radius}, else: pad
    end
  end

  def index(_creatures), do: []

  # An exit pad is one only inside an instanced map: the Eldan Teleporter of the Tideborn tower
  # (34604), the tower's way out, has its one capture in Ellevar, 70 m under the tower.
  defp leads_out?(creature_id, world_id) do
    case Instances.portal(creature_id) do
      {:ok, %{direction: :exit}} -> BezgelorWorld.Instances.Rules.instanced?(world_id)
      _ -> true
    end
  end

  @doc """
  The look rule of Creature2 `creature_id` (see "Lit and dim"): its animation priorities
  `[{model_sequence_id, prerequisite_id}]` in order, when at least one has a prerequisite and
  every prerequisite is one the server reads from the quest log; else nil.
  """
  @spec lit_rule(non_neg_integer()) :: lit_rule()
  def lit_rule(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         [_ | _] = priorities <- priorities(row),
         [_ | _] = conditions <- for({_sequence, p} <- priorities, p != 0, do: p),
         true <- Enum.all?(conditions, &VisibilityGates.quest_gate?/1) do
      priorities
    else
      _ -> nil
    end
  end

  defp priorities(row) do
    for i <- 0..4,
        sequence = Map.get(row, :"modelSequenceIdAnimationPriority0#{i}") || 0,
        sequence != 0,
        do: {sequence, Map.get(row, :"prerequisiteIdPriority0#{i}") || 0}
  end

  @doc """
  Is a pad of look rule `rule` lit for a player with quest log `log`: is the first animation
  priority whose prerequisite holds a conditional one? Always for a rule of nil.
  """
  @spec lit?(lit_rule(), QuestLog.t() | nil) :: boolean()
  def lit?(nil, _log), do: true

  def lit?(rule, log) do
    log = log || QuestLog.new()

    case Enum.find(rule, fn {_sequence, p} -> p == 0 or VisibilityGates.shown?(p, log) end) do
      {_sequence, prerequisite} -> prerequisite != 0
      nil -> false
    end
  end

  @doc """
  Player `guid` moved to `position`: a walk-in portal it stepped into (and sees) is used, by
  its connection (`{:use_portal, unit_id}`). The per-player state is `:portal_pads` in its
  player info (`Teleporters.state()`).
  """
  @spec moved(map(), non_neg_integer(), {float(), float(), float()}) :: map()
  def moved(state, guid, position), do: moved(state, guid, nil, position)

  # A step that passes within this of a walk-in portal's centre without using it is logged with its distance, so
  # a "walked through it, nothing happened" report gives the numbers (retest F1 round 2 logged nothing at all);
  # for a trigger wider than that, within 2 m outside it.
  @near_miss 4.0

  @doc """
  Player `guid` moved from `from` to `position`: as `moved/3`, and a walk-in portal the step
  from one to the other passes through also counts (`crossed?/3`). A walking client reports
  its position a step at a time, so a player who walks through a portal whose trigger is
  0.5 m round its centre (Morek Throg's Lair In and Out, Stormtalon's Lair In and Out) seldom
  reports a position inside it (retest A19 step 3: "portal does nothing"). A pad the player
  is still disarmed for (arrived on it, or just used it) is not crossed, and neither is one on
  the first step after an arrival. `door_used` (`(state, guid, unit_id) -> state`) runs when a door
  without a press (`walk_in_door?/1`) is used: walking in is the use of its unit, so an Explorer's door
  mission counts it as it counts a press.
  """
  @spec moved(
          map(),
          non_neg_integer(),
          {float(), float(), float()} | nil,
          {float(), float(), float()},
          (map(), non_neg_integer(), non_neg_integer() -> map())
        ) ::
          map()
  def moved(state, guid, from, position, door_used \\ fn state, _guid, _unit_id -> state end) do
    with [_ | _] = pads <- Map.get(state, :portal_pads, []),
         %{} = info <- state.player_info[guid] do
      prior = Map.get(info, :portal_pads)

      # Most steps are nowhere near a portal: with no pad close enough to fire, be crossed or be
      # logged as a near miss, and none to re-arm, the step leaves everything as it was.
      if quiet?(pads, prior, from, position),
        do: state,
        else: step(state, guid, info, pads, prior, from, position, door_used)
    else
      _ -> state
    end
  end

  defp step(state, guid, info, pads, prior, from, position, door_used) do
    {fired, disarmed} =
      Teleporters.step(pads, position, prior) |> crossing(pads, prior, from, position)

    state = put_in(state.player_info[guid], Map.put(info, :portal_pads, disarmed))

    cond do
      fired == nil ->
        near_miss(state, info, pads, from, position)

      hidden?(info, fired.guid) ->
        state

      walk_in_quest_door?(fired.creature_id) ->
        use_quest_door(state, guid, info, fired)

      lit?(Map.get(fired, :lit), Map.get(info, :quests)) ->
        use_pad(state, guid, info, fired, door_used)

      true ->
        dim_pad(state, info, fired)
    end
  end

  @doc """
  Is the step from `from` (nil: a position alone) to `to` one `moved/4` has nothing to do for? The
  player is disarmed for no pad (`prior` an empty set: not the first step after an arrival, and no
  pad still to re-arm), and no pad stands within its reach sideways of the step's box: its
  trigger's radius (`Teleporters.step/4`, `crossed?/3`) or its near-miss distance, whichever is
  larger. Every test of the step then finds nothing, and the disarmed set it would store is the
  empty one it has.
  """
  @spec quiet?([pad()], MapSet.t() | nil, tuple() | nil, tuple()) :: boolean()
  def quiet?(pads, %MapSet{} = prior, from, {tx, _, tz} = to) do
    if MapSet.size(prior) == 0 do
      {fx, _, fz} = from || to
      {x0, x1} = {min(fx, tx), max(fx, tx)}
      {z0, z1} = {min(fz, tz), max(fz, tz)}
      default = Teleporters.radius()

      not Enum.any?(pads, fn %{position: {px, _, pz}} = pad ->
        reach = max(@near_miss, (Map.get(pad, :radius) || default) + 2.0)
        px >= x0 - reach and px <= x1 + reach and pz >= z0 - reach and pz <= z1 + reach
      end)
    else
      false
    end
  end

  def quiet?(_pads, _prior, _from, _to), do: false

  # No pad fired where the player now stands: one the step from `from` passed through, unless the
  # player was disarmed for it (or this is the first step after an arrival: `prior` nil).
  defp crossing({nil, disarmed}, pads, %MapSet{} = prior, {_, _, _} = from, to) do
    case Enum.find(pads, &(not MapSet.member?(prior, &1.id) and crossed?(&1, from, to))) do
      nil -> {nil, disarmed}
      pad -> {pad, MapSet.put(disarmed, pad.id)}
    end
  end

  defp crossing(result, _pads, _prior, _from, _to), do: result

  # A step longer than this is not a walk (a fall through the map, a missed arrival): never a crossing.
  @max_step 20.0
  # As `Teleporters.step/4`: the player stands within this height of the pad's centre.
  @standing_band 8.0

  @doc """
  Does the step from `from` to `to` pass through `pad`: within its radius sideways, with the
  closest point within #{@standing_band} m of its height, the step no longer than #{@max_step} m.
  """
  @spec crossed?(pad(), {number(), number(), number()}, {number(), number(), number()}) ::
          boolean()
  def crossed?(%{position: {px, py, pz}, radius: radius}, {fx, fy, fz}, {tx, ty, tz}) do
    {dx, dy, dz} = {tx - fx, ty - fy, tz - fz}
    flat2 = dx * dx + dz * dz

    t = if flat2 > 0, do: min(max(((px - fx) * dx + (pz - fz) * dz) / flat2, 0.0), 1.0), else: 0.0
    {cx, cy, cz} = {fx + t * dx, fy + t * dy, fz + t * dz}

    flat2 + dy * dy <= @max_step * @max_step and abs(cy - py) <= @standing_band and
      (cx - px) * (cx - px) + (cz - pz) * (cz - pz) <= radius * radius
  end

  defp near_miss(state, info, pads, {_, _, _} = from, to) do
    near =
      for pad <- pads,
          {flat, rise, t} = closest(pad, from, to),
          # once a pass: the step that goes by the centre, not each step near it
          t > 0.0 and t < 1.0 and rise <= @standing_band and
            flat <= max(@near_miss, pad.radius + 2.0),
          do: {flat, pad}

    case near do
      [] ->
        state

      near ->
        {flat, pad} = Enum.min_by(near, &elem(&1, 0))
        name = Map.get(Map.get(info, :character) || %{}, :name) || "player"

        Logger.info(
          "[Portal] #{name} passes portal #{pad.creature_id} (unit #{pad.guid}) in world #{state.zone_id} " <>
            "#{:erlang.float_to_binary(flat / 1, decimals: 1)} m from its centre (trigger " <>
            "#{:erlang.float_to_binary(pad.radius / 1, decimals: 1)} m): not used; step #{fmt(from)} -> #{fmt(to)}, " <>
            "portal at #{fmt(pad.position)}"
        )

        state
    end
  end

  defp near_miss(state, _info, _pads, _from, _to), do: state

  defp fmt({x, y, z}),
    do: "{#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)}}"

  # The closest the step from `from` to `to` comes to `pad`'s centre: {sideways distance, height difference,
  # where along the step (0 to 1)}.
  defp closest(%{position: {px, py, pz}}, {fx, fy, fz}, {tx, ty, tz}) do
    {dx, dy, dz} = {tx - fx, ty - fy, tz - fz}
    flat2 = dx * dx + dz * dz
    t = if flat2 > 0, do: min(max(((px - fx) * dx + (pz - fz) * dz) / flat2, 0.0), 1.0), else: 0.0
    {cx, cy, cz} = {fx + t * dx, fy + t * dy, fz + t * dz}
    {:math.sqrt((cx - px) * (cx - px) + (cz - pz) * (cz - pz)), abs(cy - py), t}
  end

  @doc """
  Player `guid` was carried within the zone (an in-world teleport): the next move disarms the
  portals it stands in instead of using them, as at a world entry.
  """
  @spec arrived(map(), non_neg_integer()) :: map()
  def arrived(state, guid) do
    case state.player_info[guid] do
      %{} = info -> put_in(state.player_info[guid], Map.delete(info, :portal_pads))
      _ -> state
    end
  end

  # A unit the player's quest state does not show (Zone.VisibilityGates), or one it used up.
  defp hidden?(info, unit_id) do
    MapSet.member?(Map.get(info, :gated_units) || MapSet.new(), unit_id) or
      MapSet.member?(Map.get(info, :hidden_units) || MapSet.new(), unit_id)
  end

  # A pad the client shows dim for this player: not used (logged, so a report can tell).
  defp dim_pad(state, info, pad) do
    name = Map.get(Map.get(info, :character) || %{}, :name) || "player"

    Logger.info(
      "[Portal] #{name} steps onto portal #{pad.creature_id} (unit #{pad.guid}) in world #{state.zone_id}: dim (its quest prerequisite is not met), not used"
    )

    state
  end

  # A quest's door (`walk_in_quest_door?/1`): the move its press would make, for a player who holds the quest.
  # The connection makes it once the client is in (`source: :objective`, `Teleport.wait_ms/1`).
  defp use_quest_door(state, guid, info, pad) do
    log = Map.get(info, :quests)
    entry = ObjectiveTeleports.exit_unit(pad.creature_id, log)

    cond do
      entry == nil or not VisibilityGates.shown?({:quest_held, entry.quest}, log) ->
        state

      # Still arriving: not used, and not spent either, so walking on into it works.
      Arrival.arriving?(info) ->
        update_in(state.player_info[guid].portal_pads, &MapSet.delete(&1, pad.id))

      true ->
        with %{connection: connection} when is_pid(connection) <- info do
          name = Map.get(Map.get(info, :character) || %{}, :name) || guid

          Logger.info(
            "[Portal] #{name} steps into portal #{pad.creature_id} (unit #{pad.guid}) of quest #{entry.quest} " <>
              "in world #{state.zone_id}: moves them to world #{entry.to.world_id} (#{entry.label})"
          )

          :telemetry.execute([:bezgelor, :portal_pad, :use], %{count: 1}, %{
            creature_id: pad.creature_id,
            world_id: state.zone_id
          })

          send(connection, {:teleport_to, Map.put(entry.to, :source, :objective)})
        end

        state
    end
  end

  defp use_pad(state, guid, info, pad, door_used) do
    case info do
      %{connection: connection} when is_pid(connection) ->
        name = Map.get(info.character || %{}, :name) || guid

        Logger.info(
          "[Portal] #{name} steps into portal #{pad.creature_id} (unit #{pad.guid}) in world #{state.zone_id}"
        )

        :telemetry.execute([:bezgelor, :portal_pad, :use], %{count: 1}, %{
          creature_id: pad.creature_id,
          world_id: state.zone_id
        })

        send(connection, {:use_portal, pad.guid})
        if walk_in_door?(pad.creature_id), do: door_used.(state, guid, pad.guid), else: state

      _ ->
        state
    end
  end
end
