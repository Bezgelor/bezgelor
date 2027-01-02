defmodule BezgelorWorld.Scripts.GhostpyreHiddenPath do
  @moduledoc """
  The Hidden Path of Ghostpyre Plains (Northern Wastes, world 1658), for the Explorer dailies "OPERATIONS: Maintaining
  Communications" (7104, 7105): the Central Signal Flare (34166) stands on a cliff, 26 m over the ledge with the Hidden
  Path switch (12982). Using the switch did nothing, and nothing else leads up (#4062, #4064).

  The client has the slab of this path: Creature2 34309, "Hidden Path - Northern Wilds PC - Explorer Object", a Platform
  unit, and its model is the rock the cliff is built of. No capture holds one, and no table names a place. An Explorer who
  uses the switch gets twelve of them, for them alone, in a stair from the ledge round to the top of the cliff.

  Designed (docs/design/designed-values.md, "The Hidden Path of Ghostpyre Plains"): the places and the time. They were
  computed from the collision meshes of the slab and of the map's props: each slab is 2.2 m over the one before and
  reaches under the next, nothing is less than 3 m over the way, and none lies on the ledge, where its user stands.
  A use while the slabs stand starts their time again.

  The Hidden Paths of the Northern Wilds are `BezgelorWorld.Scripts.ExplorerHiddenPaths`.
  """
  use BezgelorWorld.Script, map: 1658

  alias BezgelorWorld.Script.Context

  @switch 12_982
  @slab 34_309
  @explorer 3
  # EntityType Platform: the client lets a player stand on it.
  @platform 11
  # How far the flat of a slab is over its origin (the model's collision mesh).
  @surface 5.25
  @stands_ms 60_000

  # Where each slab is walked on, from the ledge to the top.
  @steps [
    {-28_312.0, -725.7, -29_069.0},
    {-28_317.0, -723.5, -29_065.0},
    {-28_312.0, -721.3, -29_061.0},
    {-28_318.0, -719.1, -29_058.0},
    {-28_313.0, -716.9, -29_054.0},
    {-28_318.0, -714.7, -29_050.0},
    {-28_324.0, -712.5, -29_047.0},
    {-28_330.0, -710.3, -29_050.0},
    {-28_330.0, -708.1, -29_055.0},
    {-28_324.0, -705.9, -29_058.0},
    {-28_319.0, -703.7, -29_062.0},
    {-28_310.0, -701.5, -29_062.0}
  ]

  @doc "Where the slabs are walked on, from the ledge to the top of the cliff."
  def steps, do: @steps

  @doc "How far a slab's origin is under where it is walked on (m)."
  def surface, do: @surface

  @doc "How long the slabs stand after the last use of the switch (ms)."
  def stands_ms, do: @stands_ms

  @impl true
  def on_activate(%{type: :player, guid: guid, path: @explorer}, %{creature_id: @switch}, kind, ctx)
      when kind != :scan do
    slabs = if Context.spawned(ctx, tag(guid)) == [], do: slabs(guid), else: []
    [{:timer, {:crumble, guid}, @stands_ms} | slabs]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:crumble, guid}, _data, _ctx), do: [{:despawn, {:spawned, tag(guid)}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp slabs(guid) do
    for {x, y, z} <- @steps do
      {:spawn, @slab, {x, y - @surface, z},
       entity_type: @platform, keep_height: true, yaw: 0.0, only_for: guid, tag: tag(guid)}
    end
  end

  defp tag(guid), do: {:hidden_path, guid}
end
