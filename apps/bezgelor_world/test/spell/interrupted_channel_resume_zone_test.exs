defmodule BezgelorWorld.Spell.InterruptedChannelResumeZoneTest do
  @moduledoc """
  Report 1941: a creature interrupted out of a channelled telegraph with no cast bar (Dagun
  Packleader's Gnashing Teeth, Spell4 34564, castTime 0, creature 24111) gets no Moment of
  Opportunity and stood idle for good: the facing it held for the cast was never let go, and
  while one is held the creature neither swings nor chases.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @kick 38_017
  @pos {1000.0, 10.0, 1000.0}
  @packleader 24_111
  @gnashing_teeth 34_564

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 2, position: @pos, health: 1_000_000, level: 20)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "a creature interrupted out of a channel without a cast bar attacks again", ctx do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), creature_id: @packleader, health: 5_000_000, level: 3)

    # It casts Gnashing Teeth as its attack, so the cast under way is known.
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :attack_override, @gnashing_teeth))
    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    # The channel is under way: it holds the facing its telegraph was placed with.
    eventually(fn -> Map.has_key?(creature(ctx.zone, guid), :facing_held) end, 8_000, "never started its channel")

    cast(ctx.zone, ctx.player, @kick, guid)

    # The channel is stopped by the knockdown.
    eventually(
      fn -> map_size(zone_state(ctx.zone).creature_casters[guid].pending) == 0 end,
      3_000,
      "the channel was not stopped"
    )

    swings = Map.get(creature(ctx.zone, guid), :swing, 0)

    eventually(
      fn -> Map.get(creature(ctx.zone, guid), :swing, 0) > swings end,
      12_000,
      "stood idle after the interrupt"
    )
  end

  test "a facing held for a cast that was taken away is let go, and the creature attacks", ctx do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), creature_id: @packleader, health: 5_000_000, level: 3)
    Instance.creature_enter_combat(ctx.zone, guid, ctx.player)

    # As after a force-removed cast: no cast bar, nothing left that reports going off.
    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        c |> Map.merge(%{facing_held: 0.0, casting_until: nil}) |> Map.delete(:facing_release_at)
      end)

    swings = Map.get(creature(ctx.zone, guid), :swing, 0)
    eventually(fn -> Map.get(creature(ctx.zone, guid), :swing, 0) > swings end, 12_000, "stood idle, its facing held")
  end
end
