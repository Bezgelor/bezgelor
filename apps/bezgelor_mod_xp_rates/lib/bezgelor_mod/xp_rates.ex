defmodule BezgelorMod.XpRates do
  @moduledoc """
  XP rates: multiplies the experience a realm hands out. AzerothCore's `Rate.XP.*` settings, as a module.

  Settings (changed from the admin portal, no restart):

    * `realm_rate`: the multiplier, 1.0 to 10.0 (1.0 leaves XP as it is).
    * `kills`, `quests`, `other`: which sources it multiplies. `other` is everything that is not a kill or a
      quest (exploration, challenges, events). A GM grant is never multiplied.

  The hook sits before the entitlement bonus and the rested bonus, so a x3 realm also pays rested XP three
  times as fast; the "+50% rested" the client shows stays true.
  """

  use Bezgelor.Module,
    id: :xp_rates,
    name: "XP rates",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary: "Multiplies the experience a realm hands out.",
    url: "https://dred.bezgelor.com/modules/xp_rates"

  alias Bezgelor.Hooks.XpAward

  @reason_gm 1
  @reason_kill 2
  @reason_quest 3

  @impl true
  def hooks, do: [filter: [xp_award: 50]]

  @impl true
  def settings do
    [
      realm_rate: [
        type: :float,
        default: 1.0,
        min: 1.0,
        max: 10.0,
        doc: "XP multiplier for everyone"
      ],
      kills: [type: :boolean, default: true, doc: "Multiply experience from kills"],
      quests: [type: :boolean, default: true, doc: "Multiply experience from quests"],
      other: [
        type: :boolean,
        default: true,
        doc: "Multiply every other source (exploration, challenges, events)"
      ]
    ]
  end

  @impl true
  def filter(:xp_award, %XpAward{reason: reason, amount: amount} = award, %{settings: settings}) do
    rate = settings.realm_rate

    if reason != @reason_gm and rate != 1.0 and source_on?(reason, settings) do
      %{award | amount: round(amount * rate), modifiers: [{:xp_rates, rate} | award.modifiers]}
    else
      award
    end
  end

  defp source_on?(@reason_kill, settings), do: settings.kills
  defp source_on?(@reason_quest, settings), do: settings.quests
  defp source_on?(_reason, settings), do: settings.other
end
