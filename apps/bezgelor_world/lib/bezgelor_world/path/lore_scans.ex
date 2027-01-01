defmodule BezgelorWorld.Path.LoreScans do
  @moduledoc """
  Units a Scientist's scanbot scans whether or not an open mission counts them: the scan is its own
  reward (a lab's report, a scripted achievement, a buff). The Defile's Power Infuser Control Panel
  and Greater Primals are targets of a path mission as well (`Path.Scientist`).

  A scan normally needs an open scan mission that names the creature (`Zone.PathHooks`): the server
  then marks the unit scannable for the player (with the message of the mission's type,
  `Path.Scientist.marker/2`) and the scanbot scans it. A lore target is scanned the same way
  without one: the server marks it with the `creature_info` given here, the scanbot scans it once per
  visit (or each time, a `repeatable` target), the info's own buff (spell4IdBuff00) goes to the
  scanner, and the unit's own scripts hear the scan (`on_activate(player, unit, :scan, ctx)`,
  `Zone.ScriptHooks.unit_used/5`). Which achievements a scan awards is in
  `BezgelorWorld.Progress.ScriptedAwards.for_scan/2`.

  Targets are keyed by world and creature: the same Creature2 can stand in several worlds with a
  different report in each (the Eldan Information Construct, 25040, is in most Exo-Labs).

  Designed (docs/design/designed-values.md, "The Eldan Information Construct of Exo-Lab 71"): the
  client data links no PathScientistCreatureInfo to these units, so the one used to mark them is
  chosen. The client draws its scan icon over a unit only when the info has a Scientist mission or a
  spell reward; the Everstar Grove construct uses 762, the info of "DIAGNOSTICS: Sentient Creations"
  (mission 3269, "Scan the Eldan Information Constructs", the Defile): a NexusForever-based server
  marked it with 762 and the client showed the scan icon, where infos with no mission or spell
  (389, 45, 150) did not.
  """

  # {world_id, creature_id} => %{creature_info: PathScientistCreatureInfo id, repeatable: boolean}
  @targets %{
    # The Eldan Information Construct of Exo-Lab 71, the Arboretum (Everstar Grove, world 990)
    {990, 25_040} => %{creature_info: 762},
    # The three Tower Control Panels of the Ancient Tower (Northern Wilds, world 426): each scan
    # ticks a row of "Tower Control Panels" (3362), `Scripts.AncientTowerConsoles`. 506 is a raw
    # scan info with no buff, loot or mission (prerequisiteIdRawScan 2966, as 497, the Northern
    # Wilds' Eldan Statue's): a NexusForever-based server marked the consoles with it and the
    # client showed the scan icon.
    {426, 11_181} => %{creature_info: 506},
    {426, 11_188} => %{creature_info: 506},
    {426, 11_189} => %{creature_info: 506},
    # The same construct in Exo-Lab 729 (Northern Wilds, world 426), with the same info
    {426, 25_040} => %{creature_info: 762},
    # The Eldan Statue of the Northern Wilds (37219). Info 497, chosen for it (designed), is a raw scan
    # (scientistCreatureFlags 128, prerequisiteIdRawScan 2966) whose buff is the Eldan Infusion (49501);
    # the statue's Eldan Power (40380) is `Scripts.EldanStatue`. Scanned again to renew it.
    {426, 37_219} => %{creature_info: 497, repeatable: true},
    # The Power Infuser Control Panel of "Power of the Resonator" (3242), the Defile, described "Raw Scan" in
    # its Creature2 row: a scan says whether it has power (`Scripts.PowerOfTheResonator`), before it is a step
    # of the mission as well. 753 is the mission's own info.
    {1061, 56_579} => %{creature_info: 753, repeatable: true},
    # The Greater Primals of the Defile's nurseries ("Power of the Primal Elements" 3247): each scan infuses the
    # scientist with the element (`Scripts.PrimalInfusions`). 755 is the raw scan info whose buff (63211) says
    # "You are infused with Elemental Power"; that it is theirs is read from the text (derived).
    {1061, 56_644} => %{creature_info: 755, repeatable: true},
    {1061, 56_645} => %{creature_info: 755, repeatable: true},
    {1061, 56_646} => %{creature_info: 755, repeatable: true},
    {1061, 56_647} => %{creature_info: 755, repeatable: true},
    {1061, 56_648} => %{creature_info: 755, repeatable: true},
    {1061, 56_649} => %{creature_info: 755, repeatable: true},
    # The Primal Water Springs of Ellevar ("Scientist Raw Scan Ellevar - T1"). 654 is the raw scan info whose own spell
    # is "Spawn Water Ball" (46099); that it is theirs is read from the names (derived). The ball is
    # `Scripts.PellWaterTotems`'. Scanned again for the next one.
    {22, 47_623} => %{creature_info: 654, repeatable: true}
  }

  @doc "The lore target of `creature_id` in world `world_id`, or nil."
  @spec target(non_neg_integer() | nil, non_neg_integer() | nil) :: map() | nil
  def target(world_id, creature_id), do: Map.get(@targets, {world_id, creature_id})

  @doc "Is `creature_id` a lore target in world `world_id`?"
  @spec target?(non_neg_integer() | nil, non_neg_integer() | nil) :: boolean()
  def target?(world_id, creature_id), do: Map.has_key?(@targets, {world_id, creature_id})

  @doc "Every lore target: `[{world_id, creature_id, target}]`."
  @spec all() :: [{non_neg_integer(), non_neg_integer(), map()}]
  def all, do: for({{world, creature}, t} <- @targets, do: {world, creature, t})
end
