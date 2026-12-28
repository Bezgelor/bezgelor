defmodule BezgelorWorld.Scripts.Housing.ScienceLab do
  @moduledoc """
  The Science Lab (HousingPlugItem 192, a 1x1 plot plug; GitHub #1020; text 479005). A finished plug
  stands a Bubbling Liquid (Creature2 56332) at two of the cell's beakers
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference): a liquid is drunk ("Drinking", Spell4 31722, 2 s). Three spells are named
  "Housing - Science Lab - Lab Accident Transformation" (62901 to 62903, 5 minutes, the player looks like a medusa, a
  steamglider or a golden jabbit), and the client offers no liquid to a player who has one of them, or the Bot
  Workshop's disguise (41433), on them.

  **Designed** (docs/design/designed-values.md, "Science Lab"): which of the three a drink brings is drawn at random. A
  transformation ends when its player leaves the residence, as its spells ask (they hold in the housing world alone).
  Logs `[Script] ScienceLab`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @liquid 56_332
  @accidents [62_901, 62_902, 62_903]
  # The Bot Workshop's Spiderbot Disguise.
  @spiderbot 41_433

  @doc "The Bubbling Liquid's Creature2 id."
  def liquid, do: @liquid

  @doc "The Spell4 ids of what can happen to who drinks."
  def accidents, do: @accidents

  @doc "The Spell4 ids of the looks a player has one at a time: the lab's and the Bot Workshop's."
  def disguises, do: [@spiderbot | @accidents]

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @liquid}, kind, ctx)
      when kind in [:activate, :plain] do
    if Enum.any?(disguises(), &Context.has_aura?(ctx, player, &1)) do
      :ok
    else
      accident = Enum.random(@accidents)
      [{:log, :info, "#{player} drank: #{accident}"}, {:apply_aura, player, accident}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: PlugUnits.put_away(ctx, player, @accidents)

  def on_remove_from_map(_entity, _ctx), do: :ok
end
