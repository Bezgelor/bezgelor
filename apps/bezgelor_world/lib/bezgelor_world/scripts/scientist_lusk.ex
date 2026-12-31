defmodule BezgelorWorld.Scripts.ScientistLusk do
  @moduledoc """
  Scientist Lusk of "Indigenous Intelligence" (Quest2 3668, Exile, Coldburrow Cavern in the Northern Wilds; GitHub #1341):
  he sits in the soup of the Skeech Pot, head and shoulders above it (his place is in `designed_spawns.json`). As recordings
  of the retail quest show ([2018](https://www.youtube.com/watch?v=GVFRAFZiURI&t=1110), 18:30 to 18:43;
  [2014](https://www.youtube.com/watch?v=SJpYBvc5Npw&t=445), 7:25 to 7:51 and 17:54):

    * found, he says "Skeech... ambushed us. Hurry! Save the others!" (LocalizedText 422426);
    * 5 s later he goes under, straight down, and 7 s after the line he is gone;
    * the pot is empty for a player who has found him. The quest's summary says they were "too late to save" him.

  Each recording shows one player's client. That he goes for the one who found him and stays for everybody else is our
  reading, so only that client is told of his way down and the unit itself stays as it is. How far down is read from his
  name over the pot (docs/design/designed-values.md, "Scientist Lusk in the pot").
  """
  use BezgelorWorld.Script, map: 426

  alias BezgelorCore.EntityClock
  alias BezgelorProtocol.Packets.World.ServerEntityCommand
  alias BezgelorWorld.Script.Context

  @quest 3668
  @lusk 12_484
  @line 422_426
  # QuestState: accepted; achieved and completed.
  @accepted 1
  @done [2, 3]

  @stays_ms 5_000
  @sinks_ms 2_000
  @depth 1.3

  @impl true
  def on_objective_update(%{guid: player}, @quest, 0, found, ctx) when found > 0 do
    for %{guid: lusk} <- Context.creatures(ctx, @lusk),
        action <- [
          {:say, lusk, {:text_id, @line}},
          {:timer, {:sinks, player}, @stays_ms, lusk},
          {:timer, {:gone, player}, @stays_ms + @sinks_ms, lusk}
        ],
        do: action
  end

  def on_objective_update(_player, _quest, _index, _done, _ctx), do: :ok

  @impl true
  def on_timer({:sinks, player}, lusk, ctx) do
    with %{position: {x, y, z} = from} = unit <- Context.creature(ctx, lusk) do
      down = %{
        type: :set_position_path,
        positions: [from, {x, y - @depth, z}],
        speed: @depth / (@sinks_ms / 1_000),
        spline_type: :linear,
        spline_mode: :one_shot,
        offset: 0,
        blend: true
      }

      [tell(player, unit, down)]
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, player}, lusk, _ctx), do: [{:hide_from, player, lusk}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Dropped: he is in his pot again, for a client that has him still (on his way down) as for one that has not.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, nil, _old, ctx) do
    for %{guid: lusk} = unit <- Context.creatures(ctx, @lusk),
        action <- [
          {:cancel_timer, {:sinks, player}},
          {:cancel_timer, {:gone, player}},
          {:show_to, player, lusk},
          tell(player, unit, %{type: :set_position, position: unit.position, blend: false})
        ],
        do: action
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if found?(ctx, player),
      do: for(%{guid: lusk} <- Context.creatures(ctx, @lusk), do: {:hide_from, player, lusk}),
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp found?(ctx, player) do
    case Context.quest_state(ctx, player, @quest) do
      @accepted ->
        match?([found | _] when found > 0, Context.quest_objectives(ctx, player, @quest))

      state ->
        state in @done
    end
  end

  # That player's client alone. (No turn along the way: he looks where he did.)
  defp tell(player, unit, command) do
    commands = [
      %{type: :set_move_defaults, blend: false},
      command,
      %{type: :set_rotation, rotation: unit.rotation, blend: false}
    ]

    {:packet, player,
     %ServerEntityCommand{guid: unit.guid, time: EntityClock.now(), commands: commands}}
  end
end
