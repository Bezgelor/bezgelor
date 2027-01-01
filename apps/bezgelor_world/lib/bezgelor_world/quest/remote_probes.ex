defmodule BezgelorWorld.Quest.RemoteProbes do
  @moduledoc """
  Projectionbots: a player uses a supply unit and steers a small probe by remote control, whose action bar does the
  quest's steps. "Dominion Reserves" (Quest2 6440) and "Detonator Duplicates" (6346) in Auroria, and the Stealthbot of
  "Bot's Eye View" (5393) in Whitevale.

  The client tables name every part but the link between them, which is read from the quest tags of the rows
  ("Q6346 - Projection Probe Bot Supply", "Q6346 - Protostar Cloner Probe") and from the supplies' own prerequisite:
  10591 lets 29491 be used with 6346 accepted and outside vehicle 28230, 10590 lets 28231 be used with 6440 accepted
  and outside vehicle 29059. The Stealthbot's rows are tagged and named alike: the "Stealthbot Controller" 23022 and its
  spell "Stealth Bot" 29499, the vehicle "Radiant Legion Stealth Bot" 22527, and a bar of three spells tagged Q5393. The bars are `BezgelorWorld.Zone.Mounts.vehicle_bar/1`.

  The probe is a vehicle of the player's own, summoned as a mount is. A recording of both quests shows the pilot back on
  foot beside the supply when the connection ends, so these ends of the ride put them there
  (`{:mount, player, probe, returns: true}`): the bar's Sever Connection (77161, a Disembark effect), the quest's last
  step, its abandonment. docs/design/designed-values.md, "Projectionbots (6346, 6440)".
  """

  @probes %{
    29_491 => %{quest: 6346, vehicle: 28_230},
    28_231 => %{quest: 6440, vehicle: 29_059},
    23_022 => %{quest: 5393, vehicle: 22_527}
  }

  @type probe :: %{quest: non_neg_integer(), vehicle: non_neg_integer()}

  @doc "The supply units (Creature2 ids)."
  @spec supplies() :: [non_neg_integer()]
  def supplies, do: Map.keys(@probes)

  @doc "Is Creature2 `creature_id` a supply?"
  @spec supply?(non_neg_integer()) :: boolean()
  def supply?(creature_id), do: is_map_key(@probes, creature_id)

  @doc "What supply `creature_id` gives, or nil."
  @spec probe(non_neg_integer()) :: probe() | nil
  def probe(creature_id), do: Map.get(@probes, creature_id)

  @doc "The probe of `quest_id`, or nil."
  @spec for_quest(non_neg_integer()) :: non_neg_integer() | nil
  def for_quest(quest_id),
    do: Enum.find_value(@probes, fn {_, p} -> p.quest == quest_id && p.vehicle end)
end
