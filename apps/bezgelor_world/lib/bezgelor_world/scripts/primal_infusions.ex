defmodule BezgelorWorld.Scripts.PrimalInfusions do
  @moduledoc """
  The Greater Primals of the Defile's nurseries (Creature2 56644 to 56649, "SPECIMEN SURVEY: Power of the
  Primal Elements", path mission 3247): a Scientist's scan of one infuses the scientist with its element.

  The client has a spell for each ("M3247 - Water Ball - Scientist Raw Scan", 63162, and its five siblings):
  for two minutes a bar holds "Throw Primal Water Orb" (63165), thrown at a friend or a foe. The six share a
  stack group that holds one (1798, stackCap 1), so a new infusion takes the place of the old, as the
  mission's closing line says: "opposing elements can't be assimilated". There is no cooldown. A throw uses
  the orb up: the client's "Lose Water Ball" (63189) and its siblings take the infusion away.

  Designed (docs/design/designed-values.md, "Power of the Primal Elements"): that every scan infuses, not
  only the one the survey counts, and that a throw is what loses the orb. No recording shows either.
  """
  @infusions %{
    56_644 => 63_176,
    56_645 => 63_172,
    56_646 => 63_167,
    56_647 => 63_162,
    56_648 => 63_185,
    56_649 => 63_180
  }

  # The throw on the bar of each infusion => the infusion.
  @throws %{
    63_165 => 63_162,
    63_170 => 63_167,
    63_175 => 63_172,
    63_179 => 63_176,
    63_184 => 63_180,
    63_188 => 63_185
  }

  @doc "Greater Primal creature => the infusion its scan gives."
  def infusions, do: @infusions

  @doc "The throw spell of each infusion => the infusion."
  def throws, do: @throws

  defmodule Primal do
    @moduledoc "The scan of a Greater Primal (`BezgelorWorld.Scripts.PrimalInfusions`)."
    use BezgelorWorld.Script, creature: [56_644, 56_645, 56_646, 56_647, 56_648, 56_649]

    # The scientist is the infusion's own caster, so that the stack group's cap of one, which the server
    # counts for each caster, holds between the infusions of two Primals.
    @impl true
    def on_activate(%{guid: player}, %{creature_id: primal}, :scan, _ctx),
      do: [{:apply_aura, player, BezgelorWorld.Scripts.PrimalInfusions.infusions()[primal]}]

    def on_activate(_player, _unit, _kind, _ctx), do: :ok
  end

  defmodule Throw do
    @moduledoc "The throw of an orb (`BezgelorWorld.Scripts.PrimalInfusions`)."
    use BezgelorWorld.Script, spell: [63_165, 63_170, 63_175, 63_179, 63_184, 63_188]

    @impl true
    def on_cast(caster, spell, _targets, _ctx),
      do: [{:remove_aura, caster, BezgelorWorld.Scripts.PrimalInfusions.throws()[spell], :any}]
  end
end
