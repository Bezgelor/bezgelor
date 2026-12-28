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

  The player is told, while deliveries are still to be made. Putting the uniform on says how they are made.
  A gift pressed with somebody else's recipient selected says so in the client's own words, the failure text
  of the gift's own SetBusy prerequisite. A gift that finds no taker with no recipient selected says again how
  deliveries are made: with nobody selected a gift hits only what its splash reaches, and "not the right
  recipient" would be the wrong answer. The first line's wording is ours (docs/design/designed-values.md,
  "Dicey Deliveries' bar").
  """
  use BezgelorWorld.Script,
    spell: [
      76_240,
      76_260,
      76_294,
      76_296,
      76_297,
      76_588,
      76_589,
      76_590,
      76_591,
      76_592,
      76_759
    ]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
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
  # Uniform => its quest.
  @uniform_quests %{76_240 => 9758, 76_588 => 9759}
  @uniforms Map.keys(@uniform_quests)
  @accepted 1

  # The deliveries are the quest's second step (QuestObjective 18688 Thayd / 18728 Illium), and it counts
  # eight.
  @deliveries_step 1
  @deliveries 8
  # SetBusy (Spell4Effects effectType 107), the row a gift's own failure text hangs on.
  @set_busy 107
  @how "Target a package recipient, then press the gift that suits their race on your bar."

  @impl true
  def on_cast(player, @remove_outfit, _targets, _ctx),
    do: for(uniform <- @uniforms, do: {:remove_aura, player, uniform})

  def on_cast(player, uniform, _targets, ctx) when uniform in @uniforms do
    if delivering?(ctx, player, @uniform_quests[uniform]), do: [line(player, @how)], else: :ok
  end

  def on_cast(player, gift, targets, ctx) do
    {recipient, quest} = Map.fetch!(@gifts, gift)

    # The unit aimed at comes before those of the splash (`Spell.Caster`, targets in selection order).
    unit = List.first(List.delete(targets, player))

    cond do
      Context.quest_state(ctx, player, quest) != @accepted ->
        :ok

      standing(ctx, unit) == recipient ->
        [{:use_unit, player, unit}]

      not delivering?(ctx, player, quest) ->
        :ok

      {standing(ctx, Context.target(ctx, player)), quest} in Map.values(@gifts) ->
        wrong(player, gift)

      true ->
        [line(player, @how)]
    end
  end

  # The creature id of a living unit, or nil.
  defp standing(ctx, unit) do
    with true <- is_integer(unit),
         %{creature_id: creature_id, alive?: true} <- Context.creature(ctx, unit) do
      creature_id
    else
      _ -> nil
    end
  end

  # The client's own words: the failure text of the prerequisite on the gift's SetBusy row.
  defp wrong(player, gift) do
    with %{prerequisiteIdTargetApply: id} <-
           Enum.find(Store.get_spell4_effects(gift), &(Map.get(&1, :effectType) == @set_busy)),
         {:ok, %{localizedTextIdFailure: text_id}} <- Store.get_prerequisite(id),
         {:ok, text} when is_binary(text) and text != "" <- BezgelorData.get_text(text_id) do
      [line(player, text)]
    else
      _ -> :ok
    end
  end

  defp delivering?(ctx, player, quest) do
    Context.quest_state(ctx, player, quest) == @accepted and
      (Enum.at(Context.quest_objectives(ctx, player, quest) || [], @deliveries_step) || 0) <
        @deliveries
  end

  defp line(player, text), do: {:packet, player, ServerChat.system(text)}
end
