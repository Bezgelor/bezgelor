defmodule BezgelorWorld.Zone.StatueVistaTest do
  @moduledoc """
  "VISTA: Stay Tuned" (Explorer mission 2419, Illium, GitHub #4497): the Maintenance Platform Control did nothing, and nothing
  else leads to the top of the Emperor's statue. It carries the player up (`objective_teleports.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store

  @moduletag timeout: 300_000

  @world 22
  @control 61_372
  @foot {-3214.5, -891.8, -1264.3}
  # The vista's own place: PathExplorerNode 713.
  @vista 32_868
  @anchor 61_653

  defp place(id) do
    {:ok, l} = Store.get_world_location(id)
    {{l.position0, l.position1, l.position2}, l.radius}
  end

  defp distance({a, b, c}, {x, y, z}),
    do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  test "the control carries an explorer to the top of the statue, inside the vista" do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 866_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    guid =
      enter(zone, connection(),
        id: 44_970 + System.unique_integer([:positive]),
        position: @foot,
        character: [level: 42, faction_id: 166, path: 3],
        health: 50_000
      )

    assert [control] = creatures_of(zone, @control, @foot, 5.0)
    Instance.activate_unit(zone, guid, control.entity.guid, :cast, 1)
    assert_receive {:teleport_to, location}, 8_000

    {vista, radius} = place(@vista)
    assert location.world_id == @world
    assert distance(location.position, vista) < radius

    # The way down stands on top too.
    assert [_] = creatures_of(zone, @anchor, location.position, 12.0)
  end
end
