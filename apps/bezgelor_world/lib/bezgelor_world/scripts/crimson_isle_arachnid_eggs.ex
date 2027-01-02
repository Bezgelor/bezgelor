defmodule BezgelorWorld.Scripts.CrimsonIsleArachnidEggs do
  @moduledoc """
  The Arachnid Eggs of Crimson Isle (Creature2 24716, 34 captured spawns in world 870): the eggs of "Egg Smasher"
  (challenge 253, General, TargetGroup 2622 = 24716). A player who walks over one smashes it, as one of Coldburrow
  Cavern's is smashed (`BezgelorWorld.Scripts.ColdburrowXenobiteEggs`); GitHub #983: players ran over them, heard
  the client's squish, and the eggs stayed. An attack on an egg still breaks it.

  `sweep: true`: a step across the egg between two looks (250 ms) counts too, for a rider on a fast mount.

  Designed (docs/design/designed-values.md).
  """
  use BezgelorWorld.Script, creature: [24_716], range: 2.0, sweep: true

  alias BezgelorWorld.Scripts.ColdburrowXenobiteEggs

  @impl true
  def on_enter_range(player, ctx), do: ColdburrowXenobiteEggs.on_enter_range(player, ctx)
end
