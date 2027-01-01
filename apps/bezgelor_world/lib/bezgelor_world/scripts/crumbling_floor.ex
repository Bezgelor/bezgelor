defmodule BezgelorWorld.Scripts.CrumblingFloor do
  @moduledoc """
  The Crumbling Floor above the Nursery in Blighthaven (Grimvault, world 1061), the way in of "The Never-Ending
  Corruption" (9013; issue 3265).

  The floor (Creature2 52496, "Crumbling Floor - Q9013") is in the captured data as an object spawn of entity type 4
  (Door) on the map's prop 3766416, under the step's marker (WorldLocation2 40798). It has no activate spell: nobody
  uses it. Below it, on the floor of the entrance hall, stands the captured, invisible Crumbling Floor Knockback
  Target (59946), and Spell4 70394 is "Knockback - Nursery Crumbling Floor": a 2 s cast with a telegraph of 30 m that
  throws the players in it 25 m away from the target and knocks them down.

  A recording of the live game shows how they go together (https://www.youtube.com/watch?v=pELeR-F4CAE&t=1576s): a
  player without the quest rides onto the marker of the whole floor; 0.7 s later the floor breaks up and falls, the
  player with it; the red telegraph lies on the hall's floor and ends 2 s after the arrival. The player is still high
  above it then, is neither thrown nor knocked down, and lands at full health. The cast is for who stands under the
  falling floor.

  So a player who comes within `reach/0` of the whole floor has the target cast, and the floor opens `break_ms/0`
  later. Who comes while it is open falls through, with no other cast.

  Designed (docs/design/designed-values.md, "The Crumbling Floor"): the reach, and how long the floor stays open
  (`open_ms/0`, renewed by every arrival and for as long as somebody is within reach): the recording does not show the
  floor again. Logs `[CrumblingFloor]`.
  """
  @reach 3.0

  use BezgelorWorld.Script, creature: [52_496], range: @reach, sweep: true

  require Logger

  alias BezgelorWorld.Script.Context

  @target 59_946
  @knockback 70_394
  # The telegraph's radius: in the recording it spares the player who falls, some 45 m above it as the cast ends.
  @height 30.0
  @break_ms 700
  @open_ms 30_000

  @doc "How near the middle of the floor a player breaks it (m)."
  def reach, do: @reach

  @doc "From the arrival to the break (ms), as recorded."
  def break_ms, do: @break_ms

  @doc "How long the floor stays open after the last player came (ms)."
  def open_ms, do: @open_ms

  @impl true
  def on_load(_ctx), do: {[], %{broken?: false}}

  @impl true
  def on_enter_range(player, ctx) do
    if Context.state(ctx).broken? do
      [{:timer, :close, @open_ms, nil}]
    else
      Logger.info("[CrumblingFloor] breaks under #{Map.get(player, :name)}")

      casts =
        for target <- Context.creatures(ctx, @target),
            do: {:cast, target.guid, @knockback, target.guid, max_height: @height}

      {casts ++ [{:timer, :break, @break_ms, nil}, {:timer, :close, @open_ms, nil}],
       %{broken?: true}}
    end
  end

  # The close timer has one name, so a later arrival starts it anew.
  @impl true
  def on_timer(:break, _data, _ctx), do: [{:door, :self, :open}]

  def on_timer(:close, _data, ctx) do
    if Enum.any?(Context.players(ctx), &Context.in_range?(ctx, &1.guid)),
      do: [{:timer, :close, @open_ms, nil}],
      else: {[{:door, :self, :close}], %{broken?: false}}
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
