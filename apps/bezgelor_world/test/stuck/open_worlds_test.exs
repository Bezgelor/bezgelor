defmodule BezgelorWorld.Stuck.OpenWorldsTest do
  @moduledoc """
  Where `/c stuck` (and a Holo-Crypt wake in a world without one) takes a player with no bind point, for every open
  world of the client's tables: to a Holo-Crypt or terminal, else the nearest start location of the world, else the
  world's first WorldLocation2, so the player stays in the world. GitHub #2961 changed that for one world, Palaver
  Point (3519), where any place is as shut in as the player: `/c stuck` leads out of it, and a player who died there
  wakes at its Holo-Crypt, which the client's map has, or without one at the arrival, by the return transits.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Zone
  alias BezgelorData.Store
  alias BezgelorWorld.{HoloCrypt, Stuck}
  alias BezgelorWorld.Instances.Rules

  @here {0.0, 0.0, 0.0}
  @palaver_point 3519
  # WorldLocation2 of its arrival, where the transits land.
  @palaver_arrival 53_094

  # Open worlds of the game with no start location and no Holo-Crypt in a capture: Farside, the Northern Wastes,
  # Star-Comm Basin, the Crimson Badlands and Arcterra. Each has Holo-Crypts in the client's map.
  @marker_worlds [1421, 1658, 2979, 2997, 3335]

  test "only Palaver Point sends an unbound player to the faction's starting zone; the others stay in their world" do
    worlds = open_worlds()
    assert [@palaver_point | @marker_worlds] -- worlds == []

    for world <- worlds, faction <- [166, 167] do
      ctx = %{world_id: world, position: @here, faction_id: faction, bind: nil}
      {:ok, location, kind, _label} = Stuck.destination(ctx)

      if world == @palaver_point do
        assert kind == :faction_start
        assert location.world_id == Zone.default_spawn(faction).world_id
      else
        assert {world, location.world_id, location.position} == {world, world, expected(ctx)}
      end
    end
  end

  test "a Holo-Crypt wake stays in its world everywhere, in Palaver Point too" do
    {:ok, arrival} = BezgelorProtocol.Teleport.world_location(@palaver_arrival)

    for world <- open_worlds(), faction <- [166, 167] do
      ctx = %{world_id: world, position: @here, faction_id: faction, bind: nil, wake: true}
      {:ok, location, kind, _label} = Stuck.destination(ctx)
      assert {world, location.world_id, location.position} == {world, world, expected(ctx)}
      assert kind in [:resurrection_point, :zone_entry]
    end

    for faction <- [166, 167] do
      ctx = %{world_id: @palaver_point, position: @here, faction_id: faction, bind: nil, wake: true}
      assert {:ok, _crypt, :resurrection_point, "the Holo-Crypt"} = Stuck.destination(ctx)

      {:ok, location, :zone_entry, _} =
        Stuck.destination(Map.merge(ctx, %{crypts: [], terminals: []}))

      assert location.position == arrival.position
    end
  end

  test "a world without a start location: its Holo-Crypt, else its first WorldLocation2" do
    for world <- @marker_worlds, faction <- [166, 167] do
      ctx = %{world_id: world, position: @here, faction_id: faction, bind: nil}
      assert {:ok, location, :resurrection_point, "the Holo-Crypt"} = Stuck.destination(ctx)
      assert location.world_id == world

      ctx = Map.merge(ctx, %{crypts: [], terminals: []})
      assert {:ok, location, :zone_entry, "the entry of this zone"} = Stuck.destination(ctx)
      assert location.position == first_marker(world)
    end
  end

  defp open_worlds do
    for %{id: id} <- Store.list(:worlds),
        not Rules.instanced?(id),
        Store.get_world_locations_for_world(id) != [],
        do: id
  end

  defp expected(ctx) do
    case HoloCrypt.open_world(ctx) do
      {:ok, location, _label} -> location.position
      nil -> start(ctx) || first_marker(ctx.world_id)
    end
  end

  defp start(ctx) do
    Zone.starts()
    |> Enum.filter(&(&1.world_id == ctx.world_id))
    |> Enum.map(& &1.position)
    |> Enum.min_by(&Stuck.distance(&1, ctx.position), fn -> nil end)
  end

  defp first_marker(world) do
    wl = world |> Store.get_world_locations_for_world() |> Enum.min_by(& &1.id)
    {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
  end
end
