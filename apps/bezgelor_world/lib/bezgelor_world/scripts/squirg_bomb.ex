defmodule BezgelorWorld.Scripts.SquirgBomb do
  @moduledoc """
  "Place and Detonate the Munitions" (If You Can't Beat Them, Blow Them Up, Exile 5532 and Dominion 5719, Squirg Cave,
  Whitevale): the bomb between the player's cast and the finished step.

  The only effect of the cast, Spell4 30716 "Plant Squirg Bomb" (`BezgelorWorld.Quest.ZoneAbilities`), is a RavelSignal
  to retail's server script. Recordings of the live game (https://www.youtube.com/watch?v=1xsZ9J9W2D0&t=749, two more in
  docs/design/designed-values.md) and the client's tables have what that script did:

    * as the cast ends the red target sign (Creature2 24343 "Bomb Marker") goes and the bomb (24424 "Squirg Bomb") lies in
      its place;
    * the bomb casts Spell4 30878 "Q5532 - Squirg Bomb Explosion": a red circle of 15 m grows for 6 s, then it blows up.
      The Squirg at the circle's edge outlive that in the recordings and nobody stands further in, so it hurts nobody
      here (`visual_only`; the row and what speaks for whom are in docs/design/designed-values.md);
    * 1 s after the blast the step is done and the bomb fades.

  What burns afterwards are two units of the client's own (`designed_scenery.json`), shown to who has done the step by
  their visibility prerequisite 8165: 24667, the smoldering floor, and 25487, the slime that drips from the queen's egg.

  A player who leaves the game while the fuse burns finds the step open, the sign in its place, and plants again.
  """
  use BezgelorWorld.Script, spell: 30_716

  alias BezgelorWorld.Script.Context

  @sign 24_343
  @bomb 24_424
  @explosion 30_878

  # The 6 s cast of 30878 and the second the recording has between the blast and the finished step.
  @done_ms 7_000

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    case Enum.find_value(targets, &sign(ctx, &1)) do
      nil -> :ok
      sign -> plant(player, sign, Context.now(ctx))
    end
  end

  @impl true
  def on_timer({:done, player, _planted}, %{sign: sign, bomb: bomb}, _ctx),
    # (the sign's own gate, 20152, keeps it from who has done the step; it is back for who dropped the quest meanwhile)
    do: [{:use_unit, player, sign}, {:show_to, player, sign}, {:despawn, {:spawned, bomb}}]

  # (`planted`, the time, tells the bombs of a player apart who left the game and came back before the blast)
  defp plant(player, sign, planted) do
    {yaw, _pitch, _roll} = sign.rotation
    bomb = {:bomb, player, planted}

    [
      {:hide_from, player, sign.guid},
      {:spawn, @bomb, sign.position, tag: bomb, yaw: yaw, keep_height: true},
      {:set_flags, {:spawned, bomb}, %{fixed_facing: true, invulnerable: true, passive: true}},
      # (at itself by name: `:self` is no unit in a spell's script, and a cast at a unit that is not there ends before its Go)
      {:cast, {:spawned, bomb}, @explosion, {:spawned, bomb}, visual_only: true},
      {:timer, {:done, player, planted}, @done_ms, %{sign: sign.guid, bomb: bomb}}
    ]
  end

  defp sign(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{creature_id: @sign} = sign -> sign
      _ -> nil
    end
  end
end
