defmodule BezgelorWorld.Zone.Xt9ComplexPadsTest do
  @moduledoc """
  The XT-9 Element Augment Complex (Auroria, issue 3149): "Augment Aggression" (7953) sends a player into it, and the Eldan
  Dig Door (37753) on the teleport pad outside, at the Windfall Digsite, moved nobody. The door has no activate spell, so it
  is walked into. The pad inside, under the complex's exit marker, leads out again.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MapPads

  @moduletag timeout: 300_000

  @world 22
  @outside 29_846
  @inside 29_847
  @dig_door 37_753

  test "a player who walks onto the Eldan Dig Door stands in the complex, and gets out again" do
    zone = pad_zone(@world)
    id = walker()

    for faction <- [166, 167] do
      unit_carries(zone, id, @dig_door, @outside, @inside, faction)
      carries(zone, id, @inside, @outside, faction)
    end
  end

  test "nobody stands where a player who comes back to them is carried off" do
    assert beside_pad(@world, @outside) == [@dig_door]
    assert beside_pad(@world, @inside) == []
    assert behind_pad(@world, [@dig_door, "wl29846-wl29847:out"]) == []
  end
end
