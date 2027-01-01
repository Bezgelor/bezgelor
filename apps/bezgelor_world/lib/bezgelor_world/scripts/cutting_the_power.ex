defmodule BezgelorWorld.Scripts.CuttingThePower do
  @moduledoc """
  "Cutting the Power" (Dominion 7898, Exile 8042, Grimvault; GitHub #2076): the Timed Explosive (39904) a player sets off at
  a Corrupted Generator explodes.

  The use counts the generator, and the client's own gate (prerequisite 15881) then takes the explosive out of that
  player's view. Its activate spell (41764) has an Activate and a RavelSignal to a script of retail's, and no row of the client
  names an explosion for it, so it only vanished.

  Designed (docs/design/designed-values.md): a bomb in the same place and with the same look casts "Timed Explosive
  Detonation" (41142), the spell of the other quest with a planted Timed Explosive (`Scripts.FirebombTheForges`): a red circle grows
  for 3 s, then it blows up. It is for show (`visual_only`): that spell knocks down who stands in its 12 m circle, and
  nothing says that this explosive did. A player who sets off the same explosive again while its bomb burns gets no second one.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @explosive 39_904
  # The bomb of Firebomb the Forges: the client shows it to everybody (no visibility gate), at the explosive's size.
  @bomb 38_052
  # The look of 39904 (its one Creature2DisplayGroup entry).
  @display 24_352
  @detonation 41_142

  # The cast time of 41142, and how long the client draws the blast on the bomb (as at the forges).
  @fuse_ms 3_000
  @blast_ms 1_100

  @impl true
  def on_load(_ctx), do: {[], %{burning: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @explosive} = explosive, :activate, ctx) do
    tag = {:bomb, player, explosive.guid}
    burning = Context.state(ctx).burning

    if MapSet.member?(burning, tag),
      do: :ok,
      else: {blow_up(explosive, tag), %{burning: MapSet.put(burning, tag)}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:gone, tag}, _data, ctx) do
    burning = Context.state(ctx).burning
    {[{:despawn, {:spawned, tag}}], %{burning: MapSet.delete(burning, tag)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp blow_up(explosive, tag) do
    {yaw, pitch, roll} = explosive.rotation

    [
      {:spawn, @bomb, explosive.position,
       tag: tag, yaw: yaw, pitch: pitch, roll: roll, display_info: @display, keep_height: true},
      {:set_flags, {:spawned, tag}, %{fixed_facing: true, invulnerable: true, passive: true}},
      {:cast, {:spawned, tag}, @detonation, :self, visual_only: true},
      {:timer, {:gone, tag}, @fuse_ms + @blast_ms, nil}
    ]
  end
end
