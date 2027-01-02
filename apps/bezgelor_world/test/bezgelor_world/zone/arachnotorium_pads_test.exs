defmodule BezgelorWorld.Zone.ArachnotoriumPadsTest do
  @moduledoc """
  The Arachnotorium (Celestion, issue 3149): "Unwinding Webs" (8816) sends a player down into it, and the teleport pad in
  the Verdant Vale moved nobody. QuestDirections list the cave and then WorldLocation2 38138 for a player anywhere else; the
  cave's exit marker, 38139, is the pad inside. The client's map draws a teleport pad at both.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MapPads

  @moduletag timeout: 300_000

  @world 51
  @outside 38_138
  @inside 38_139
  @myyn 46_664
  # A unit of the quest inside the cave.
  @near_inside 46_698

  test "a player who walks onto the pad stands in the cave, and gets out again" do
    zone = pad_zone(@world)
    id = walker()
    landing = carries(zone, id, @outside, @inside, 167)

    assert creatures_of(zone, @near_inside, landing, 160.0) != [],
           "the quest's units are not here"

    carries(zone, id, @inside, @outside, 167)
  end

  test "nobody stands where a player who comes back to them is carried off, Myyn Longweed at the surface neither" do
    assert beside_pad(@world, @outside) == []
    assert beside_pad(@world, @inside) == []
    assert behind_pad(@world, ["wl38138-wl38139:in", "wl38138-wl38139:out"]) == []

    assert [at] =
             for({@myyn, at} <- units(@world), distance(at, place(@outside)) < 60.0, do: at)

    assert distance(at, place(@outside)) < 8.0
  end
end
