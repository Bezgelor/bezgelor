defmodule BezgelorWorld.Scripts.OvernightDelivery do
  @moduledoc """
  Overnight Delivery (Quest2 6431, Farside, Fatalis Fields; GitHub #923): "Travel to the
  landing site in Fatalis Fields" (QuestObjective 9881, EnterArea, marker 22508, radius 34 m) and "Set off a
  signal flare to guide Captain Deena's client at the landing site" (9882: type 11 with no `data` and no
  TargetGroup, marker 22509 at the site). The flare, Spell4 33669 "Signal Flare - Farside - T2E1.1 - Q6431",
  is a Fluff and a RavelSignal for retail's script, and no table grants it: the step stayed at 0/1.

  `BezgelorWorld.Quest.Abilities` puts the flare on the tracker for the step (`@designed_casts`); a cast of it
  within `reach/0` of the landing site while the quest is accepted does the step. Designed
  (docs/design/designed-values.md, "Quest abilities"): the reach is the landing site's marker (34 m) with a
  few metres' margin, so a reported spot 34.6 m from its centre counts. Farther away the player is
  told where to set it off.
  """
  use BezgelorWorld.Script, spell: [33_669]

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context

  @quest 6431
  @accepted 1
  # WorldLocation2 22508, the landing site (world 1421).
  @site {3668.9, -728.3, -6208.1}
  @reach 40.0

  @too_far "Set off the signal flare at the landing site in Fatalis Fields."

  @doc "How near the landing site the flare must be set off (m)."
  def reach, do: @reach

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at} <- Context.player(ctx, player),
         {:near, true} <- {:near, Context.distance(at, @site) <= @reach},
         objective when is_integer(objective) <- Abilities.designed_cast_objective(spell4_id) do
      [{:advance_objective, player, objective, 1}]
    else
      {:near, false} -> [{:packet, player, ServerChat.system(@too_far)}]
      _ -> :ok
    end
  end
end
