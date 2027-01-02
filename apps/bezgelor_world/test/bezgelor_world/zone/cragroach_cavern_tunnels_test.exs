defmodule BezgelorWorld.Zone.CragroachCavernTunnelsTest do
  @moduledoc """
  Cragroach Cavern (Auroria, issue 3149): "Miner Yeti Report" (7698) is given inside it. The three holes that lead down
  took a press and moved nobody, and the ladders back up did not stand. Each hole and its ladder name each other's place.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MapPads

  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @world 22
  # {unit, the marker beside it, the marker at the other end}
  @tunnels [
    # Mozyk Quarry, Greystone Hill and Hycrest Cemetery: the hole down, then the ladder up.
    {37_812, 29_887, 29_927},
    {37_804, 29_927, 29_887},
    {37_813, 29_946, 29_928},
    {37_803, 29_928, 29_946},
    {37_814, 29_932, 29_867},
    {37_802, 29_867, 29_932}
  ]

  test "each hole and each ladder leads to the other end of its tunnel" do
    zone = pad_zone(@world)
    id = walker()

    for {creature, here, there} <- @tunnels do
      near = place(here)
      guid = enter_at(zone, id, near, 166)
      assert [unit | _] = creatures_of(zone, creature, near, 10.0), "#{creature} stands nowhere"

      # Beside it, within the press's reach.
      {x, y, z} = unit.entity.position
      Instance.update_entity_position(zone, guid, {x + 1.5, y, z})
      Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

      assert_receive {:teleport_to, %{world_id: @world, position: landing}},
                     5_000,
                     "#{creature} carries nobody"

      assert distance(landing, place(there)) < 0.5, "#{creature} lands at #{inspect(landing)}"
      leave(zone, guid)
    end
  end
end
