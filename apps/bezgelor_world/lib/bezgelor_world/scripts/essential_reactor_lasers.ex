defmodule BezgelorWorld.Scripts.EssentialReactorLasers do
  @moduledoc """
  "Lasers!" (achievement 3562, type 12, value 5): "Kill 5 creatures using lasers in the Essential Reactor Room" of
  Exo-Site N22, Celestion. The room's lasers are the Eldan Security Beams that run over its floor (Creature2 33874,
  `BezgelorWorld.Zone.Hazards`), and their circle hurts the room's machines as it hurts a player.

  A creature that dies in the room by a beam's own hit is one step for the players who take quest credit for its kill,
  so for whoever fought it there. The room is the client's WorldLocation2 26626 ("Essential Reactor Room" of quest text
  293657), 55 m around its place. The same beams run in a lab further down, 300 m below: kills there do not count.

  Designed (docs/design/designed-values.md, "Scripted achievements"): that the beam's hit has to be the last one.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @lasers 3_562
  @beam 33_874
  @room {2546.547, -1208.625, -1589.828}
  @radius 55.0

  @impl true
  def on_unit_death(%{type: :creature, position: at, credited: players}, killer, ctx) when is_integer(killer) do
    with %{creature_id: @beam} <- Context.creature(ctx, killer),
         true <- Context.distance(at, @room) <= @radius do
      for guid <- players, do: {:award_step, guid, @lasers}
    else
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok
end
