defmodule BezgelorWorld.Zone.QuestCrystals do
  @moduledoc """
  Fragments fall off the primal crystals of Tanglevine Village (Farside) while a player on "Power Denied" (7728) or
  "Cut Off the Source" (7729) breaks one, as a recording of the retail quest shows
  (https://www.youtube.com/watch?v=4euUaA8luac&t=1864): about one for each tenth of the crystal's health, ten in all.
  They are for show: breaking the crystal does the step (`BezgelorWorld.Quest.ObjectiveRules.crystal_item/1`), and what
  lies there is gone about a second later.

  The zone calls `before_hit/3` before a creature takes damage and `hit/2` after it: the hit that breaks the crystal
  also does the step, so whether the player wants fragments is read first.
  """

  alias BezgelorCore.Entity
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Zone.{Loot, PlayerQuests}

  @type crystal :: %{
          node: Entity.t(),
          item: pos_integer(),
          guid: non_neg_integer(),
          collects?: boolean()
        }

  @doc "The crystal `target` as `attacker` is about to hit it, and whether they have a step for it; nil for any other unit."
  @spec before_hit(map(), non_neg_integer(), non_neg_integer()) :: crystal() | nil
  def before_hit(state, attacker, target) do
    with %{entity: %Entity{creature_id: creature_id} = node} <-
           state.zone_creatures.creatures[target],
         item when is_integer(item) <- ObjectiveRules.crystal_item(creature_id) do
      info = state.player_info[attacker]

      %{
        node: node,
        item: item,
        guid: attacker,
        collects?: info != nil and PlayerQuests.collecting?(info, item)
      }
    else
      _ -> nil
    end
  end

  @doc "The crystal has been hit, and may be broken: a fragment falls for each step of its health it has passed."
  @spec hit(map(), crystal() | nil) :: map()
  def hit(state, nil), do: state

  def hit(state, %{node: node, item: item, guid: guid, collects?: collects?}) do
    # (A broken crystal goes at once.)
    health =
      case state.zone_creatures.creatures[node.guid] do
        %{entity: %Entity{health: health}} -> health
        _ -> 0
      end

    pieces = if collects?, do: lost(node, health) - lost(node, node.health), else: 0
    state = Loot.virtual_mined(state, guid, node, item, pieces)

    if health > 0, do: state, else: Loot.mined_gone(state, node.guid)
  end

  # How many of its fragments a crystal has lost at `health`.
  defp lost(%{creature_id: id, max_health: max}, health),
    do: trunc((max - max(health, 0)) * ObjectiveRules.pieces(id) / max)
end
