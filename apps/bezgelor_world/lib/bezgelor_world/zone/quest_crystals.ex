defmodule BezgelorWorld.Zone.QuestCrystals do
  @moduledoc """
  Fragments fall off the primal crystals of Tanglevine Village (Farside) while a player on "Power Denied" (7728) or
  "Cut Off the Source" (7729) breaks one, as a recording of the retail quest shows
  (https://www.youtube.com/watch?v=4euUaA8luac&t=1864): about one for each tenth of the crystal's health, ten in all.
  They are for show: breaking the crystal does the step (`BezgelorWorld.Quest.ObjectiveRules.crystal_item/1`), and what
  lies there is gone about a second later.

  The ore of the Osun Ore Deposits of "Exanite Examination" (6733) falls off them the same way, a piece for each 852
  health (`BezgelorWorld.Quest.KillDrops.mined?/1`), but is the step's progress when it is picked up, and lies there as
  what a kill leaves does. As with a kill, the group of the player who hits it has it too.

  The zone calls `before_hit/3` before a creature takes damage and `hit/2` after it: the hit that breaks the crystal
  also does the step, so whether the player wants fragments is read first.
  """

  alias BezgelorCore.Entity
  alias BezgelorWorld.Group.ZoneHooks, as: GroupHooks
  alias BezgelorWorld.Quest.{KillDrops, ObjectiveRules}
  alias BezgelorWorld.Zone.{Creatures, Harvest, Loot, PlayerQuests}

  @type crystal :: %{
          node: Entity.t(),
          item: pos_integer(),
          guid: non_neg_integer(),
          collects?: boolean()
        }
  @type deposit :: %{node: Entity.t(), guid: non_neg_integer(), key: term()}

  @doc """
  The crystal `target` as `attacker` is about to hit it, and whether they have a step for it, or the ore deposit; nil
  for any other unit.
  """
  @spec before_hit(map(), non_neg_integer(), non_neg_integer()) :: crystal() | deposit() | nil
  def before_hit(state, attacker, target) do
    case state.zone_creatures.creatures[target] do
      %{entity: %Entity{creature_id: creature_id} = node} = creature ->
        item = ObjectiveRules.crystal_item(creature_id)

        cond do
          item != nil ->
            info = state.player_info[attacker]
            collects? = info != nil and PlayerQuests.collecting?(info, item)
            %{node: node, item: item, guid: attacker, collects?: collects?}

          KillDrops.mined?(creature_id) and not Harvest.node?(state, target) ->
            %{node: node, guid: attacker, key: Creatures.unit_ref(creature, creature_id)}

          true ->
            nil
        end

      _ ->
        nil
    end
  end

  @doc "The unit has been hit, and may be broken: a fragment falls for each step of its health it has passed."
  @spec hit(map(), crystal() | deposit() | nil) :: map()
  def hit(state, nil), do: state

  def hit(state, %{node: node, item: item, guid: guid, collects?: collects?}) do
    health = health(state, node)
    pieces = if collects?, do: lost(node, health) - lost(node, node.health), else: 0
    state = Loot.virtual_mined(state, guid, node, item, pieces)

    if health > 0, do: state, else: Loot.mined_gone(state, node.guid)
  end

  def hit(state, %{node: node, guid: guid, key: key}) do
    health = health(state, node)

    state
    |> GroupHooks.quest_credited([guid], node)
    |> Enum.filter(&is_map_key(state.player_info, &1))
    |> Enum.reduce(state, fn miner, state ->
      bags = PlayerQuests.mined_drops(state.player_info[miner], node, health, key)
      Loot.virtual_killed(state, miner, node, bags)
    end)
  end

  # (A broken one goes at once.)
  defp health(state, node) do
    case state.zone_creatures.creatures[node.guid] do
      %{entity: %Entity{health: health}} -> health
      _ -> 0
    end
  end

  # How many of its fragments a crystal has lost at `health`.
  defp lost(%{creature_id: id, max_health: max}, health),
    do: trunc((max - max(health, 0)) * ObjectiveRules.pieces(id) / max)
end
