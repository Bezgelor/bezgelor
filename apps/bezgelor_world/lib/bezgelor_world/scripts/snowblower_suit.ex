defmodule BezgelorWorld.Scripts.SnowblowerSuit do
  @moduledoc """
  "Remove Power Suit", the last button of the bar of Snowblower Stoppage's suits (Quest2 10034 Illium, 10035 Thayd).

  Each suit shows a bar by faction: set 1639 for the Dominion, whose button (80398) takes off the suit of base 55929
  (80397), and set 1646 for the Exiles, whose button (83760) takes off the one of base 58803 (83529). Thayd has both
  suits, and an Exile in the first one had a button that took nothing off. Its bar stands in the action bar's place, so
  either button takes off either suit (docs/design/designed-values.md, "Snowblower Stoppage's suits").
  When the work is done the suit comes off by itself: `BezgelorWorld.Scripts.SnowblowerSuitOff`.
  """
  use BezgelorWorld.Script, spell: [80_398, 83_760]

  @suits [80_397, 83_529]

  @impl true
  def on_cast(player, _button, _targets, _ctx),
    do: for(suit <- @suits, do: {:remove_aura, player, suit})
end
