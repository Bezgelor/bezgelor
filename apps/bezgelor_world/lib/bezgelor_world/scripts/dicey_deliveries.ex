defmodule BezgelorWorld.Scripts.DiceyDeliveries do
  @moduledoc """
  The buttons of the delivery bar of Dicey Deliveries (Quest2 9758 Thayd, 9759 Illium; GitHub #2937).

  The Delivery Worker's Uniform shows ActionBarShortcutSet 1574 / 1575: four gifts and "Remove the
  Outfit" (76759). The bar stands in the action bar's place, as every suit's does. "Just toss a generic
  package type to each recipient - you should be able to figure it out by race" (the quest's text): the
  step (QuestObjective 18688 / 18728, ActivateEntity, 8) counts a recipient given the right one. The
  recipients have no activate spell, so the client offers nothing to press on them, and what a gift or the
  last button does was retail's server script: the spells have a RavelSignal and, for a gift, a SetBusy on
  its recipient.

  Which gift is whose comes from that SetBusy row's prerequisiteIdTargetApply (an IsCreature). The row is
  for the unit the gift was aimed at (targetFlags 2); a gift also has a 4 m splash (Spell4Telegraph 13392),
  and recipients stand close together, so whoever else it hits is left alone. Counting
  the step and taking the uniform off are this script's (docs/design/designed-values.md, "Dicey
  Deliveries' bar"). With the quest's end the uniform comes off by itself:
  `BezgelorWorld.Scripts.DiceyDeliveriesUniformOff`.
  """
  use BezgelorWorld.Script,
    spell: [76_260, 76_294, 76_296, 76_297, 76_589, 76_590, 76_591, 76_592, 76_759]

  alias BezgelorWorld.Script.Context

  # Gift => its recipient and the quest.
  @gifts %{
    76_260 => {67_660, 9758},
    76_294 => {67_671, 9758},
    76_296 => {67_674, 9758},
    76_297 => {67_676, 9758},
    76_589 => {67_869, 9759},
    76_590 => {67_868, 9759},
    76_591 => {67_867, 9759},
    76_592 => {67_677, 9759}
  }
  @remove_outfit 76_759
  @uniforms [76_240, 76_588]
  @accepted 1

  @impl true
  def on_cast(player, @remove_outfit, _targets, _ctx),
    do: for(uniform <- @uniforms, do: {:remove_aura, player, uniform})

  def on_cast(player, gift, targets, ctx) do
    {recipient, quest} = Map.fetch!(@gifts, gift)

    # The unit aimed at comes before those of the splash (`Spell.Caster`, targets in selection order).
    with @accepted <- Context.quest_state(ctx, player, quest),
         [unit | _] <- List.delete(targets, player),
         %{creature_id: ^recipient, alive?: true} <- Context.creature(ctx, unit) do
      [{:use_unit, player, unit}]
    else
      _ -> :ok
    end
  end
end
