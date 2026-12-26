defmodule BezgelorWorld.Quest.InertStepsTest do
  @moduledoc """
  ActivateEntity steps whose every unit a live client offers nothing on: no activate spell, prompt or
  datacube, nothing to board, no gossip, no service and no fight (`ObjectiveRules.offers_nothing?/2`).
  The client sends no message for such a unit, so before this rule no player could do the step:
  "Listen to Elderoot" (Everything You Ever Wanted to Know 8784, reports 277 and 279), "Investigate the
  Ancient Tower" (The Tower 3667), "Eavesdrop on Conservationist Caius's conversation" (5914), "Listen
  to Clanlord Makaza" (3163), "Commune with Watcher Yalesh Sageroot" (6619), "Survive Apprentice
  Laveka's demonstration" (5925), "Escape the blast" (6901). The mapjabbit
  releases of 6963 were steps of this shape until `Abilities.spell_advanced?/1`: the spell does them.

  The step is done where it happens (`ObjectiveRules.inert_step?/2`): by coming up to its unit
  (`approach_radius/1`, the design the Vigilance brawl started with), or, with no TargetGroup and a map
  marker, by being in the marker (`marker_step?/1`). The first test stays red for any step of levels
  1-15 of that shape that neither rule nor an established other rule completes.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations}
  alias BezgelorWorld.Zone.PassThrough

  @max_level 15
  @activate_entity 5

  # The units a step names itself, as the credit rules read them: `data` when it is a creature, else the
  # group `data` names; and the objective's TargetGroup.
  defp units(o) do
    named =
      cond do
        o.data in [0, nil] -> []
        match?({:ok, _}, Store.get_creature_full(o.data)) -> [o.data]
        true -> BezgelorData.Paths.target_group_creatures(o.data)
      end

    Enum.uniq(named ++ BezgelorData.Paths.target_group_creatures(o.target_group || 0))
  end

  # Rules that complete a step of this shape by other means, each its own mechanism.
  defp done_otherwise?(o, units) do
    Bitwise.band(o.flags || 0, 0x400) != 0 or ObjectiveRules.pass_through_text?(o.id) or
      ObjectiveRules.emote_objective?(o) or Escorts.on_arrival?(o.id) or
      BezgelorWorld.Tutorial.unit_objective?(o.id) or
      ObjectiveRules.designed_credit_objective?(o.id) or
      BezgelorWorld.Script.Registry.owned_objective?(o.id) or
      o.id == 10_304 or
      BezgelorWorld.Quest.Abilities.spell_advanced?(o.id) or
      Enum.any?(units, &ObjectiveRules.anim_stand_in?(o, &1)) or tool_named?(o.id, units)
  end

  defp tool_named?(objective_id, units) do
    with {:ok, row} <- Store.get_quest_objective(objective_id),
         {:ok, text} when is_binary(text) <-
           BezgelorData.get_text(Map.get(row, :localizedTextIdShort) || 0) do
      Regex.scan(~r/creature=(\d+)/, text)
      |> Enum.any?(fn [_, id] -> String.to_integer(id) not in units end)
    else
      _ -> false
    end
  end

  # A player can do it by moving: into its marker, or up to one of its units.
  defp done_by_moving?(o, units) do
    ObjectiveRules.location_objective?(o) or
      Enum.any?(units, fn u ->
        ObjectiveRules.approach_unit?(u) and
          ObjectiveRules.matches?(o, {:activate, u}, Relations.target_groups(u))
      end)
  end

  test "every step of levels 1-15 on units a client offers nothing on can be done" do
    Relations.warm()

    stuck =
      for q <- Store.list(:quests),
          (Map.get(q, :conLevel) || 99) <= @max_level,
          {:ok, info} <- [Info.get(q.id)],
          factions = ObjectiveRules.quest_factions(q),
          o <- info.objectives,
          o.type == @activate_entity,
          units = units(o),
          units != [],
          Enum.all?(units, &ObjectiveRules.offers_nothing?(&1, factions)),
          not done_otherwise?(o, units),
          not done_by_moving?(o, units),
          do: "quest #{q.id} objective #{o.id} (units #{inspect(units)})"

    assert stuck == [], "steps no client can do:\n" <> Enum.join(stuck, "\n")
  end

  test "the rule finds the steps players and the sweep found" do
    for {creature, why} <- [
          {36_247, "Elderoot, Listen to Elderoot (8784)"},
          {9_612, "Clanlord Makaza, Listen to Clanlord Makaza (3163)"},
          {26_119, "Conservationist Caius, Eavesdrop (5914)"},
          {30_547, "Watcher Yalesh Sageroot, Commune (6619)"},
          {25_491, "Apprentice Laveka, Survive the demonstration (5925)"},
          {31_007, "Cadet Catian, Break up the fight (6604)"}
        ],
        do: assert(ObjectiveRules.approach_unit?(creature), why)

    for {quest, objective} <- [
          {3667, 4770},
          {6901, 12_933}
        ] do
      {:ok, info} = Info.get(quest)
      o = Enum.find(info.objectives, &(&1.id == objective))
      assert ObjectiveRules.marker_step?(o), "#{objective}"
      assert ObjectiveRules.location_objective?(o), "#{objective}"
    end
  end

  test "the mapjabbit releases of 6963 are done by the spell, not by their marker" do
    {:ok, info} = Info.get(6963)

    for id <- [12_893, 12_863, 12_894, 12_895] do
      o = Enum.find(info.objectives, &(&1.id == id))
      refute ObjectiveRules.marker_step?(o), "#{id}"
      refute ObjectiveRules.location_objective?(o), "#{id}"
    end
  end

  test "units the client does offer something on are left alone" do
    for {creature, why} <- [
          {33_183, "Augmentation Avatar: gossip"},
          {44_498, "Woodhaven Mailbox: the mail window"},
          {20_404, "Tempest Refuge Citizen: an activation prompt"},
          {63_388, "Shade's Eve Reveler: scared with a named tool"},
          {31_830, "Defender Velio: no step of this shape"}
        ],
        do: refute(ObjectiveRules.approach_unit?(creature), why)
  end

  test "above level 15 the sweep read levels 1-15 only: a step of that shape counts when it is listed" do
    # "Listen to Varonia Cazalon" (Trial of Courage 6339, level 35): the same shape, listed by id
    # (`@listed_approach_units`).
    {:ok, info} = Info.get(6339)
    o = Enum.find(info.objectives, &(&1.id == 9737))
    units = units(o)
    {:ok, quest} = Store.get_quest(6339)
    assert units != [] and ObjectiveRules.inert_step?(o, ObjectiveRules.quest_factions(quest))
    assert Enum.any?(units, &ObjectiveRules.approach_unit?/1)
  end

  test "checklists of units a client offers nothing on: Tourist Trap (9056) is the one nothing else does" do
    # ActivateTargetGroupChecklist (14) of any level. The others of this shape are done by a thing the text
    # says to use (rockets, grenades, a flare), by moving through the unit, or are hidden and counted by a script.
    covered =
      for q <- Store.list(:quests),
          {:ok, info} <- [Info.get(q.id)],
          o <- info.objectives,
          o.type == 14,
          ObjectiveRules.inert_step?(o, ObjectiveRules.quest_factions(q)),
          do: {q.id, o.id}

    assert covered == [{9056, 16_307}]
    assert ObjectiveRules.approach_unit?(52_632)

    for {creature, why} <- [
          {17_333, "Murgh Hut: rockets (4670)"},
          {17_397, "Cartel Slaver Shack: incendiary grenades (4743)"},
          {17_076, "Stormwing Catapult: the targeting flare (4675)"},
          {31_645, "Fire: a hidden count (6673)"},
          {32_742, "Strange Panel: checked off by an escort (6878)"},
          {39_082, "Surface Corruption: a named tool (7782)"},
          {45_720, "Power Conduit: a hidden count (8785)"},
          {51_952, "Gale: an elemental to fight (9537)"},
          {52_989, "Weave Knot: jumped through (9073)"},
          {73_500, "Primal Manifestation: jumped through (10520)"}
        ],
        do: refute(ObjectiveRules.approach_unit?(creature), why)
  end

  test "a text that names its unit by a creature of the same name names no tool (Terror in the Sky 9686)" do
    # "Gather $m(creature=65425)" in both cities; Thayd's Will o' Whims are 65430.
    assert ObjectiveRules.approach_unit?(65_425)
    assert ObjectiveRules.approach_unit?(65_430)

    # The units gathered by coming up to them: these, the Harmonious Essences of 9527, the Fresh Sourhive Honey of
    # 9531 and the Failed Deliveries of 10432 (none of those three stands in a world yet).
    assert Enum.sort(ObjectiveRules.inert_steps().gathered) == [
             61_828,
             62_288,
             65_425,
             65_430,
             72_283
           ]
  end

  test "the column: a click's reach past the unit's own hit radius, as tall as the unit" do
    # Cadet Catian: hit radius 1.0, the 5 m the brawl was designed with, 8 m high.
    assert ObjectiveRules.approach_radius(31_007) == 5.0
    assert ObjectiveRules.approach_height(31_007) == 8.0

    # Elderoot, a tree of hit radius 75 (bound to the map's tree, prop_bindings.json): the platform of
    # its Espernetic Interface (28080), 57 m from the trunk and 23 m above its foot, is in reach; 100 m
    # out on the same level is not.
    elderoot = {-338.654, -909.635, -3263.055}
    assert ObjectiveRules.approach_radius(36_247) == 79.0
    assert ObjectiveRules.approach_height(36_247) == 75.0

    assert PassThrough.crossed?(
             {-410.0, -886.0, -3259.0},
             {-395.0, -886.0, -3259.0},
             elderoot,
             79.0,
             75.0
           )

    refute PassThrough.crossed?(
             {-338.0, -909.0, -3400.0},
             {-338.0, -909.0, -3365.0},
             elderoot,
             79.0,
             75.0
           )
  end
end
