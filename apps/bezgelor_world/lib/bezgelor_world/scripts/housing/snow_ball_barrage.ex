defmodule BezgelorWorld.Scripts.Housing.SnowBallBarrage do
  @moduledoc """
  "Snow Ball Barrage" (Spell4 84032), the button of Snow Man's Land's bar (`BezgelorWorld.Scripts.Housing.SnowMansLand`).
  Whoever hits three Lopps with one has The Triple-Scoop Special (achievement 6902, scripted; text 743302 says what for).
  That the plot's Lopp Vandals are meant is read from the spell's TargetGroup 14299: them and the players' factions.
  """
  use BezgelorWorld.Script, spell: 84_032

  alias BezgelorWorld.Script.Context

  @vandal 73_132
  @triple_scoop 6_902
  @scoops 3

  @doc "The achievement, and how many Lopps one barrage has to hit for it."
  def achievement, do: {@triple_scoop, @scoops}

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    hit =
      Enum.count(Enum.uniq(targets), &match?(%{creature_id: @vandal}, Context.creature(ctx, &1)))

    if hit >= @scoops, do: [{:award, player, @triple_scoop}], else: :ok
  end
end
