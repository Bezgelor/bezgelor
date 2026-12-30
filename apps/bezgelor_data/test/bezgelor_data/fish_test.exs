defmodule BezgelorData.FishTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorData.Fish

  test "the fish of the lakes and the sea are listed" do
    # Calmwater Longsnout, Icetooth Piranha, Coastal Hunter, Larallen Sunfish
    for id <- [26127, 24073, 9609, 35411], do: assert(Fish.fish?(id))
    assert MapSet.size(Fish.all()) == 20
    assert Enum.all?(Fish.all(), &is_integer/1)
  end

  test "a swimmer that can walk too, a jellyfish in the air, and no creature are none" do
    # Ripjaw Thrasher, Terros Medusa
    for id <- [26100, 46098, 0, nil], do: refute(Fish.fish?(id))
  end
end
