defmodule BezgelorWorld.Scripts.WieldTheLightning do
  @moduledoc """
  The drills of "Wield the Lightning" (Farside, the Plasmic Equalizer; Exile Quest2 6169, Dominion 6501) blow up as the player
  detonates the bombs on them.

  "Detonate" (Spell4 43977, the quest's ability on the tracker: `BezgelorWorld.Quest.Abilities`) does the step by a row of its own
  and has a RavelSignal to retail's server script for the rest. A recording of the live game shows what that did
  (https://www.youtube.com/watch?v=vepsji3-5TI&t=1420): the cast bar ends at 23:42.65, both drills in view burst into flames
  at 23:42.9, and lightning strikes them at 23:43.97 and again at 23:44.27.

  That look is the client's Spell4VisualGroup 8823, which no spell, unit or other table names: an explosion with a burning ground
  (VisualEffect 21059) and a shock (21058), and by waits of their own, a second later, the lightning (21060) and a shake of the
  camera (21061). Played on the drills in the client they look as in the recording.

  Designed (docs/design/designed-values.md, Quests: "The bombs on the Power Drills"): that it is this group, that all six drills
  play it, when it starts, and that everybody near sees it. The burnt drills come by their own gate
  (`BezgelorWorld.Quest.RiggedDrills`).
  """
  use BezgelorWorld.Script, spell: 43_977

  alias BezgelorWorld.Script.Context

  @drill 44_567
  @blast [21_058, 21_059, 21_060, 21_061]
  # From the end of the cast to the flames.
  @blast_ms 250
  @seen_from 155.0

  @impl true
  def on_cast(player, _detonate, _targets, _ctx), do: [{:timer, {:blast, player}, @blast_ms}]

  @impl true
  def on_timer({:blast, _player}, _data, ctx) do
    for %{guid: drill} <- Context.creatures(ctx, @drill),
        visual <- @blast,
        do: {:visual_effect, drill, visual, @seen_from}
  end
end
