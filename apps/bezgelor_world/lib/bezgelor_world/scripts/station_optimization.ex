defmodule BezgelorWorld.Scripts.StationOptimization do
  @moduledoc """
  "Station Optimization" (9396, the Scientist's daily of Star-Comm Basin): what a scanned Eldan Maintenance Construct Bay
  (58829) does. The scan is `BezgelorWorld.Quest.ScanSteps`': the scanbot goes to the bay and the bar of Spell4 70263 opens for
  the player. A hit counts by that spell, which also shows the bay awake, opens it 2 s later and takes it away after 9.5 s.

  A miss counts too: the client has a spell of the bay's own for it, 70012 "Q9396 - Hacking Specialist CSI Fail", which
  advances the step by one and does the same to the bay with the same four visuals, and has a blue shock and a sound besides.

  A recording of the live game has the whole quest (https://www.youtube.com/watch?v=27IZASXYfq4&t=5105, 2015-10-11; its
  sixth scan, &t=5349, is seen from the bar to the end), a second one the first half of two scans
  (https://www.youtube.com/watch?v=5M5cqrzRdqk&t=1234, 2018-01-14). A bay that waits is red (its model's State1) and has
  nothing on it. About 3 s after the bar has closed an Eldan Support Construct (58865) appears on it and says a line in a
  bubble, with no entry in the chat. It stands there for 5.2 s, shoots straight up and is out of the picture 0.4 s later;
  the bay is still there then, dissolves 2 s later, and a new red one is there at once (`creature_respawns.json`). What the
  construct does meanwhile is the client's own: its Creature2ActionSet 3572 has it teleport in, charge a shield 3 s later
  and have it up after 2 s more.

  The client has three lines in a row for it (596137 to 596139) and the same three again further on (596404 to 596406; the
  quest's reward summons a construct as a pet, 63677). Of the four bubbles the recording shows, one is the first line and
  three are the second. It climbs at the runAir of its Creature2ModelInfo 3379, 30 m a second.

  docs/design/designed-values.md, "The bays and support constructs of Star-Comm Basin".
  """
  use BezgelorWorld.Script, map: 2979

  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Script.Context

  @bay 58_829
  @construct 58_865
  @lines [596_137, 596_138, 596_139]
  @comes_ms 2_000
  # (the client shows it about 1 s after it is told of it, when its teleport is through)
  @stays_ms 6_200
  @climbs_ms 1_000
  @climb 30.0

  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @bay, guid: bay}, :activate, ctx),
    do: scanned(player, bay, ctx)

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:missed, %{player: player, bay: bay}, ctx), do: scanned(player, bay, ctx)
  def on_signal(_name, _data, _ctx), do: :ok

  defp scanned(player, bay, ctx) do
    scanned = Context.state(ctx)

    if not MapSet.member?(scanned, bay) and Context.quest_unit_counted?(ctx, player, bay) do
      {[
         {:keep_used, player, bay},
         # (its prompt goes: the client takes a unit in use for one that cannot be activated)
         {:packet, :players, %ServerUnitInUse{unit_id: bay, in_use: true}},
         {:timer, {:comes, bay}, @comes_ms}
       ], MapSet.put(scanned, bay)}
    else
      :ok
    end
  end

  @impl true
  def on_timer({:comes, bay}, _data, ctx) do
    case Context.creature(ctx, bay) do
      %{position: at, rotation: {yaw, _, _}} ->
        [
          {:spawn, @construct, at, tag: {:construct, bay}, birth: true, yaw: yaw},
          {:say, {:spawned, {:construct, bay}}, {:line, Enum.random(@lines)}},
          {:timer, {:climbs, bay}, @stays_ms}
        ]

      nil ->
        {[], MapSet.delete(Context.state(ctx), bay)}
    end
  end

  def on_timer({:climbs, bay}, _data, ctx) do
    climb =
      for guid <- Context.spawned(ctx, {:construct, bay}),
          %{position: {x, y, z} = from, rotation: {yaw, _, _}} <- [Context.creature(ctx, guid)] do
        # (upright, and turned as it stood: it looks at a point ahead of it on its own height)
        ahead = fn height -> {x - :math.sin(yaw), height, z - :math.cos(yaw)} end
        top = y + @climb
        {:pose, guid, [{0, from, ahead.(y)}, {@climbs_ms, {x, top, z}, ahead.(top)}], :still}
      end

    climb ++ [{:timer, {:gone, bay}, @climbs_ms}]
  end

  def on_timer({:gone, bay}, _data, ctx),
    do: {[{:despawn, {:spawned, {:construct, bay}}}], MapSet.delete(Context.state(ctx), bay)}

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.StationOptimization.Bay do
  @moduledoc "A bay of `BezgelorWorld.Scripts.StationOptimization`: red while it waits, and what a missed bar does to it."
  use BezgelorWorld.Script, creature: [58_829]

  # The model's State1, which is red; State0 is the open bay.
  @waiting 4
  @missed 70_012

  @impl true
  def on_add_to_map(_ctx), do: [{:keep_stand_state, :self, @waiting}]

  # The use counts the bay, once: the QuestAdvance row of the spell does nothing in a cast of a unit's own.
  @impl true
  def on_interaction_failed(%{guid: player}, %{guid: bay}, _spell4_id, _ctx) do
    [
      # (kept first: who has used a unit up is not shown its casts)
      {:keep_used, player, bay},
      {:use_unit, player, bay},
      {:cast, :self, @missed, player},
      {:signal, :map, :missed, %{player: player, bay: bay}}
    ]
  end
end
