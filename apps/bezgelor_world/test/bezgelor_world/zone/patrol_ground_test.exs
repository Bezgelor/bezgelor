defmodule BezgelorWorld.Zone.PatrolGroundTest.Driver do
  @moduledoc false
  # Puts a walking creature in the zone and nets or frees it, as a test names.
  use BezgelorWorld.Script

  @slank 68_121
  @net 77_192

  @impl true
  def on_signal(:walk, {home, points, opts}, _ctx),
    do: [
      {:spawn, @slank, home, tag: :walker},
      {:patrol, {:spawned, :walker}, points, opts}
    ]

  def on_signal(:net, _data, _ctx), do: [{:apply_aura, {:spawned, :walker}, @net}]

  def on_signal(:free, _data, _ctx),
    do: [{:remove_aura, {:spawned, :walker}, @net, :any}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.PatrolGroundTest do
  @moduledoc """
  Two rules of the creatures' own patrol (`BezgelorWorld.Zone.Creatures`, `BezgelorCore.AI`):

    * a patrol with `ground: true` (`Script.Actions` `{:patrol, ...}`) walks on the terrain under every point
      of every leg, not between the waypoints' own heights (a hill in the way is climbed, not walked through);
    * a creature under crowd control that stops it acting (here the Festive Catcher's net, Spell4 77192, a
      Disable until removed) stands where it is while it patrols too, and walks on when freed.

  The terrain is a written heightmap of map "ProtostarWinterfest" (World 3094, whose zone loads no units of its
  own without its instance), as the chase tests write theirs.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.PatrolGroundTest.Driver

  @tmp Path.join(
         System.tmp_dir!(),
         "bezgelor_patrol_ground_#{System.unique_integer([:positive])}"
       )
  @world 3_094
  @slank 68_121
  @net 77_192

  # Ground at -100, a 6 m hill peaking at x = 120 (a ridge: the same for every z).
  defp ground(x), do: -100.0 + max(0.0, 6.0 - abs(x - 120) * 0.6)

  # One area of the map (grid 64, 64: x and z 0..512) in the layout of BezgelorData.Terrain.
  defp write_map do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 578::little-32>>

    cells =
      for _cz <- 0..15, cx <- 0..15, into: <<>> do
        for _vz <- 0..16,
            vx <- 0..16,
            into: <<>>,
            do: <<round((ground(cx * 32 + vx * 2) + 2048) * 8)::little-16>>
      end

    File.write!(Path.join(@tmp, "ProtostarWinterfest.bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end

  setup do
    write_map()
    dir = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if dir,
        do: Application.put_env(:bezgelor_data, :terrain_dir, dir),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        scripts: [{:map, [@world], Driver, nil}]
      )

    enter(zone, connection(), position: {100.0, -100.0, 100.0})
    {:ok, zone: zone}
  end

  defp walker(zone) do
    case creatures_of(zone, @slank, {100.0, -100.0, 100.0}, 200.0) do
      [c] -> c
      other -> flunk("expected one walker, got #{length(other)}")
    end
  end

  defp signal(zone, name, data), do: trigger(zone, "Driver", :on_signal, [name, data])

  defp walk(zone, opts) do
    points = [{100.0, -100.0, 100.0}, {140.0, -100.0, 100.0}]
    signal(zone, :walk, {{100.0, -100.0, 100.0}, points, opts})
    assert eventually(fn -> walker(zone).ai.state == :patrol end, 5_000)
  end

  defp aura?(zone, guid) do
    zone
    |> Instance.get_creature(guid)
    |> Map.get(:auras)
    |> Kernel.||(%{})
    |> Enum.any?(fn {_, a} -> a.spell4_id == @net end)
  end

  test "a patrol with ground: true walks over the hill, one without walks through it", %{
    zone: zone
  } do
    walk(zone, speed: 4.0, pause_ms: 0, ground: true)
    path = walker(zone).ai.movement_path

    assert length(path) > 5
    # Every point of the leg is on the ground (the map keeps heights in eighths of a metre).
    for {x, y, _z} <- path do
      assert_in_delta y,
                      ground(x),
                      0.3,
                      "the leg is at #{y} at x = #{x}, the ground is #{ground(x)}"
    end

    assert Enum.any?(path, fn {_x, y, _z} -> y > -95.0 end), "the leg does not climb the hill"
  end

  test "a patrol without ground: true keeps the heights of its waypoints", %{zone: zone} do
    walk(zone, speed: 4.0, pause_ms: 0)
    assert Enum.all?(walker(zone).ai.movement_path, fn {_x, y, _z} -> abs(y + 100.0) < 0.01 end)
  end

  test "a creature in a net stands where it is while it patrols, and walks on when it is freed",
       %{zone: zone} do
    # A short circuit at 4 m/s: a leg of 40 m takes 10 s, and the walker is netted on its way.
    walk(zone, speed: 4.0, pause_ms: 0)
    guid = walker(zone).entity.guid
    Process.sleep(1_500)

    signal(zone, :net, nil)
    assert eventually(fn -> aura?(zone, guid) end, 3_000), "the net did not land"
    Process.sleep(300)
    held_at = walker(zone).entity.position

    # Well inside its first leg, not at its start or its end.
    {x, _, _} = held_at
    assert x > 101.0 and x < 139.0, "netted at #{inspect(held_at)}"

    # It lies there for as long as the leg it was on would have taken, and then some.
    Process.sleep(11_000)
    assert walker(zone).entity.position == held_at, "a netted creature walked on"

    signal(zone, :free, nil)
    assert eventually(fn -> not aura?(zone, guid) end, 3_000), "the net stayed on"

    assert eventually(fn -> walker(zone).entity.position != held_at end, 5_000),
           "the freed creature did not walk on"
  end
end
